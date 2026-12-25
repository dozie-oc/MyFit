from datetime import date, datetime, timezone

from fastapi import APIRouter, HTTPException, status
from sqlalchemy import and_, or_
from sqlmodel import Session, select

from src.dependencies import CurrentUserDep, SessionDep
from src.models import FoodItem, FoodPortion, Meal, MealItem
from src.schemas import (
    MealCaloriesOverride,
    MealCopyRequest,
    MealCreate,
    MealItemCreate,
    MealItemOut,
    MealOut,
    MealUpdate,
    QuickMealCreate,
)
from src.routers.daily_summary import calculate_daily_summary
from src.services.food_access import visible_food
from src.services.food_service import FoodService


router = APIRouter(
    prefix="/meals",
    tags=["Meals"]
)


def build_meal_responses(
    session: Session,
    meals: list[Meal],
) -> list[MealOut]:
    """
    Build API responses for many meals using three queries in total
    (items, foods, portions) instead of several per meal.

    MealItem stores nutritional snapshots, and we resolve human-readable
    food and portion names for the client display.
    """

    if not meals:
        return []

    from src.models import FoodPortion

    meal_ids = [m.id for m in meals]

    all_items = session.exec(
        select(MealItem).where(
            MealItem.meal_id.in_(meal_ids),
            MealItem.deleted_at.is_(None)
        )
    ).all()

    items_by_meal: dict[int, list[MealItem]] = {}
    for item in all_items:
        items_by_meal.setdefault(item.meal_id, []).append(item)

    food_ids = {item.food_id for item in all_items}
    portion_ids = {
        item.portion_id for item in all_items if item.portion_id is not None
    }

    foods: dict[int, tuple[str, str]] = {}
    if food_ids:
        foods = {
            f.id: (f.name, f.kind)
            for f in session.exec(
                select(FoodItem).where(FoodItem.id.in_(food_ids))
            ).all()
        }

    portions: dict[int, str] = {}
    if portion_ids:
        portions = {
            p.id: p.name
            for p in session.exec(
                select(FoodPortion).where(FoodPortion.id.in_(portion_ids))
            ).all()
        }

    responses: list[MealOut] = []
    for meal in meals:
        out_items: list[MealItemOut] = []
        for item in items_by_meal.get(meal.id, []):
            item_dict = item.model_dump()
            food_info = foods.get(item.food_id)
            item_dict["food_name"] = (
                food_info[0] if food_info else f"Food #{item.food_id}"
            )
            item_dict["food_kind"] = (
                food_info[1] if food_info else "catalog"
            )
            item_dict["portion_name"] = (
                portions.get(item.portion_id) if item.portion_id else None
            )
            out_items.append(MealItemOut.model_validate(item_dict))

        responses.append(
            MealOut(
                id=meal.id,
                date=meal.date,
                meal_type=getattr(meal, "meal_type", "snack") or "snack",
                calories=meal.calories,
                protein=meal.protein,
                carbs=meal.carbs,
                fat=meal.fat,
                created_at=meal.created_at,
                items=out_items,
            )
        )

    return responses


def build_meal_response(
    session: Session,
    meal: Meal
) -> MealOut:
    """Build the API response for a single meal."""

    return build_meal_responses(session, [meal])[0]


@router.post(
    "",
    response_model=MealOut,
    status_code=status.HTTP_201_CREATED
)
def create_meal(
    meal_data: MealCreate,
    session: SessionDep,
    current_user: CurrentUserDep
):
    """
    Create a meal using FoodItems from the local catalogue.

    The client supplies:
        food_id + quantity (+ optional portion_id or unit)

    The backend determines:
        gram_weight
        calories
        protein
        carbs
        fat

    Everything is committed as one transaction. If any food_id is
    invalid, no partial Meal or MealItem records are created.
    """

    food_ids = [
        item.food_id
        for item in meal_data.items
    ]

    # Remove duplicates before querying the database.
    unique_food_ids = set(food_ids)

    foods = session.exec(
        select(FoodItem).where(
            FoodItem.id.in_(unique_food_ids),
            *visible_food(current_user.id, include_hidden=True),
        )
    ).all()

    foods_by_id = {
        food.id: food
        for food in foods
    }

    # Validate every requested food before creating anything.
    missing_food_ids = (
        unique_food_ids
        - foods_by_id.keys()
    )

    if missing_food_ids:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "message": "One or more food items were not found.",
                "food_ids": list(missing_food_ids)
            }
        )

    total_calories = 0.0
    total_protein = 0.0
    total_carbs = 0.0
    total_fat = 0.0

    meal = Meal(
        user_id=current_user.id,
        date=meal_data.date,
        meal_type=meal_data.meal_type or "snack",
        calories=0,
        protein=0,
        carbs=0,
        fat=0
    )

    session.add(meal)
    session.flush()

    food_service = FoodService(session=session, usda_client=None)  # type: ignore

    for item_data in meal_data.items:

        food = foods_by_id[item_data.food_id]

        try:
            gram_weight = food_service.resolve_gram_weight(
                food_id=food.id,
                quantity=item_data.quantity,
                portion_id=item_data.portion_id,
                unit=item_data.unit,
                user_id=current_user.id,
            )
        except ValueError as exc:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=str(exc),
            ) from exc

        nutrition = FoodService.calculate_nutrition_from_grams(
            food=food,
            gram_weight=gram_weight,
        )

        calories = nutrition["calories"]
        protein = nutrition["protein"]
        carbs = nutrition["carbs"]
        fat = nutrition["fat"]

        total_calories += calories
        total_protein += protein
        total_carbs += carbs
        total_fat += fat

        portion = None
        if item_data.portion_id:
            portion = food_service.get_food_portion_for_food(
                food_id=food.id,
                portion_id=item_data.portion_id,
                user_id=current_user.id,
            )

        unit = portion.unit if portion else (item_data.unit or "g")

        meal_item = MealItem(
            meal_id=meal.id,
            food_id=food.id,
            portion_id=item_data.portion_id,
            quantity=item_data.quantity,
            unit=unit,
            gram_weight=gram_weight,
            calories=calories,
            protein=protein,
            carbs=carbs,
            fat=fat,
        )

        session.add(meal_item)

    meal.calories = total_calories
    meal.protein = total_protein
    meal.carbs = total_carbs
    meal.fat = total_fat

    session.add(meal)
    session.commit()
    session.refresh(meal)

    # The summary is recalculated only after the meal transaction
    # succeeds, preventing a summary from reflecting a meal that
    # failed to be created.
    calculate_daily_summary(
        session,
        current_user.id,
        meal.date
    )

    return build_meal_response(
        session,
        meal
    )


@router.post(
    "/quick",
    response_model=MealOut,
    status_code=status.HTTP_201_CREATED,
)
def create_quick_meal(
    data: QuickMealCreate,
    session: SessionDep,
    current_user: CurrentUserDep,
):
    food = FoodItem(
        name=data.name,
        user_id=current_user.id,
        kind="quick",
        calories_per_100g=data.calories,
        protein_per_100g=data.protein,
        carbs_per_100g=data.carbs,
        fat_per_100g=data.fat,
        base_unit="g",
    )
    session.add(food)
    session.flush()

    portion = FoodPortion(
        food_id=food.id,
        user_id=current_user.id,
        name="1 entry",
        quantity=1.0,
        unit="entry",
        gram_weight=100.0,
    )
    session.add(portion)
    session.flush()

    return create_meal(
        MealCreate(
            date=data.date,
            meal_type=data.meal_type,
            items=[
                MealItemCreate(
                    food_id=food.id,
                    portion_id=portion.id,
                    quantity=1.0,
                )
            ],
        ),
        session=session,
        current_user=current_user,
    )


@router.get(
    "",
    response_model=list[MealOut]
)
def get_meals(
    session: SessionDep,
    current_user: CurrentUserDep,
    meal_date: date | None = None
):
    """
    Return the authenticated user's meals.

    A date can optionally be supplied to retrieve only meals for
    a particular day.
    """

    statement = select(Meal).where(
        Meal.user_id == current_user.id,
        Meal.deleted_at.is_(None)
    )

    if meal_date:
        statement = statement.where(
            Meal.date == meal_date
        )

    statement = statement.order_by(
        Meal.date.desc(),
        Meal.created_at.desc()
    )

    meals = session.exec(statement).all()

    return build_meal_responses(session, meals)


@router.get(
    "/{meal_id}",
    response_model=MealOut
)
def get_meal(
    meal_id: int,
    session: SessionDep,
    current_user: CurrentUserDep
):

    meal = session.exec(
        select(Meal).where(
            Meal.id == meal_id,
            Meal.user_id == current_user.id,
            Meal.deleted_at.is_(None)
        )
    ).first()

    if not meal:
        raise HTTPException(
            status_code=404,
            detail="Meal not found"
        )

    return build_meal_response(
        session,
        meal
    )


@router.put(
    "/{meal_id}",
    response_model=MealOut,
)
def update_meal(
    meal_id: int,
    meal_data: MealUpdate,
    session: SessionDep,
    current_user: CurrentUserDep,
):
    """
    Update a meal's items, date, or meal_type and immediately recalculate
    all nutrition totals and DailySummary.

    All items are validated before mutating the existing meal so failed
    updates never corrupt a saved meal.
    """

    meal = session.exec(
        select(Meal).where(
            Meal.id == meal_id,
            Meal.user_id == current_user.id,
            Meal.deleted_at.is_(None),
        )
    ).first()

    if not meal:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Meal not found",
        )

    existing_items = session.exec(
        select(MealItem).where(
            MealItem.meal_id == meal.id,
            MealItem.deleted_at.is_(None),
        )
    ).all()
    # Foods/portions already in this meal stay usable even if deleted since.
    keep_food_ids = {item.food_id for item in existing_items}
    keep_portion_ids = {i.portion_id for i in existing_items if i.portion_id}

    unique_food_ids = {item.food_id for item in meal_data.items}
    foods = session.exec(
        select(FoodItem).where(
            FoodItem.id.in_(unique_food_ids),
            or_(
                and_(*visible_food(current_user.id, include_hidden=True)),
                FoodItem.id.in_(keep_food_ids),
            ),
        )
    ).all()
    foods_by_id = {food.id: food for food in foods}

    missing_food_ids = unique_food_ids - foods_by_id.keys()
    if missing_food_ids:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "message": "One or more food items were not found.",
                "food_ids": list(missing_food_ids),
            },
        )

    food_service = FoodService(session=session, usda_client=None)  # type: ignore
    prepared_items: list[dict] = []
    total_calories = 0.0
    total_protein = 0.0
    total_carbs = 0.0
    total_fat = 0.0

    for item_data in meal_data.items:
        food = foods_by_id[item_data.food_id]
        try:
            gram_weight = food_service.resolve_gram_weight(
                food_id=food.id,
                quantity=item_data.quantity,
                portion_id=item_data.portion_id,
                unit=item_data.unit,
                user_id=current_user.id,
                keep_portion_ids=keep_portion_ids,
            )
        except ValueError as exc:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=str(exc),
            ) from exc

        nutrition = FoodService.calculate_nutrition_from_grams(
            food=food,
            gram_weight=gram_weight,
        )

        portion = None
        if item_data.portion_id:
            portion = food_service.get_food_portion_for_food(
                food_id=food.id,
                portion_id=item_data.portion_id,
                user_id=current_user.id,
                keep_portion_ids=keep_portion_ids,
            )

        unit = portion.unit if portion else (item_data.unit or "g")

        calories = nutrition["calories"]
        protein = nutrition["protein"]
        carbs = nutrition["carbs"]
        fat = nutrition["fat"]

        total_calories += calories
        total_protein += protein
        total_carbs += carbs
        total_fat += fat

        prepared_items.append(
            {
                "food_id": food.id,
                "portion_id": item_data.portion_id,
                "quantity": item_data.quantity,
                "unit": unit,
                "gram_weight": gram_weight,
                "calories": calories,
                "protein": protein,
                "carbs": carbs,
                "fat": fat,
            }
        )

    old_date = meal.date
    if meal_data.date is not None:
        meal.date = meal_data.date
    if meal_data.meal_type is not None:
        meal.meal_type = meal_data.meal_type

    now = datetime.now(timezone.utc)
    for existing_item in existing_items:
        existing_item.deleted_at = now
        session.add(existing_item)

    for item_vals in prepared_items:
        session.add(
            MealItem(
                meal_id=meal.id,
                **item_vals,
            )
        )

    meal.calories = round(total_calories, 2)
    meal.protein = round(total_protein, 2)
    meal.carbs = round(total_carbs, 2)
    meal.fat = round(total_fat, 2)

    session.add(meal)
    session.commit()
    session.refresh(meal)

    calculate_daily_summary(session, current_user.id, meal.date)
    if old_date != meal.date:
        calculate_daily_summary(session, current_user.id, old_date)

    return build_meal_response(session, meal)


@router.patch(
    "/{meal_id}/calories",
    response_model=MealOut
)
def override_meal_calories(
    meal_id: int,
    data: MealCaloriesOverride,
    session: SessionDep,
    current_user: CurrentUserDep
):
    """
    Allow the user to override the calculated calorie total.

    This is intentionally limited to calories for now. The underlying
    item-level nutritional calculation remains intact.
    """

    meal = session.exec(
        select(Meal).where(
            Meal.id == meal_id,
            Meal.user_id == current_user.id,
            Meal.deleted_at.is_(None)
        )
    ).first()

    if not meal:
        raise HTTPException(
            status_code=404,
            detail="Meal not found"
        )

    meal.calories = data.override_calories

    session.add(meal)
    session.commit()
    session.refresh(meal)

    calculate_daily_summary(
        session,
        current_user.id,
        meal.date
    )

    return build_meal_response(
        session,
        meal
    )


@router.delete(
    "/{meal_id}",
    status_code=status.HTTP_204_NO_CONTENT
)
def delete_meal(
    meal_id: int,
    session: SessionDep,
    current_user: CurrentUserDep
):
    """
    Soft-delete a meal.

    The MealItems are retained because they belong to historical
    data, but they are excluded from normal queries through the
    meal's deleted state.
    """

    meal = session.exec(
        select(Meal).where(
            Meal.id == meal_id,
            Meal.user_id == current_user.id,
            Meal.deleted_at.is_(None)
        )
    ).first()

    if not meal:
        raise HTTPException(
            status_code=404,
            detail="Meal not found"
        )

    meal_date = meal.date

    meal.deleted_at = datetime.now(timezone.utc)

    session.add(meal)
    session.commit()

    calculate_daily_summary(
        session,
        current_user.id,
        meal_date
    )

    return None



@router.post(
    "/{meal_id}/copy",
    response_model=MealOut,
    status_code=status.HTTP_201_CREATED,
)
def copy_meal(
    meal_id: int,
    data: MealCopyRequest,
    session: SessionDep,
    current_user: CurrentUserDep,
):
    source = session.exec(
        select(Meal).where(
            Meal.id == meal_id,
            Meal.user_id == current_user.id,
            Meal.deleted_at.is_(None),
        )
    ).first()
    if source is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Meal not found",
        )

    source_items = session.exec(
        select(MealItem).where(
            MealItem.meal_id == source.id,
            MealItem.deleted_at.is_(None),
        )
    ).all()

    cloned = Meal(
        user_id=current_user.id,
        date=data.date,
        meal_type=data.meal_type if data.meal_type is not None else source.meal_type,
        calories=source.calories,
        protein=source.protein,
        carbs=source.carbs,
        fat=source.fat,
    )
    session.add(cloned)
    session.flush()

    for item in source_items:
        session.add(
            MealItem(
                meal_id=cloned.id,
                food_id=item.food_id,
                portion_id=item.portion_id,
                quantity=item.quantity,
                unit=item.unit,
                gram_weight=item.gram_weight,
                calories=item.calories,
                protein=item.protein,
                carbs=item.carbs,
                fat=item.fat,
            )
        )

    session.commit()
    session.refresh(cloned)

    calculate_daily_summary(
        session,
        current_user.id,
        cloned.date,
    )

    return build_meal_response(session, cloned)
