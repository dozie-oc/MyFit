"""Meal suggestions: variety, portion sizes, own foods and dietary rules."""

from datetime import date, timedelta

import pytest
from sqlmodel import Session, SQLModel

from src.models import (
    FoodItem,
    FoodPortion,
    Meal,
    MealItem,
    Recipe,
    RecipeIngredient,
    User,
    UserGoal,
)
from src.services.recommendation_service import get_recommendation
from tests.conftest import make_test_engine

START = date(2026, 1, 5)

# name: (calories, protein, carbs, fat) per 100g
SEED = {
    "Oatmeal": (71, 2.5, 12, 1.5),
    "Banana": (89, 1.1, 23, 0.3),
    "Chicken Breast": (165, 31, 0, 3.6),
    "Brown Rice": (112, 2.6, 23, 0.9),
    "Greek Yogurt": (59, 10, 3.6, 0.4),
    "Salmon Fillet": (208, 20, 0, 13),
    "Boiled Egg": (155, 13, 1.1, 11),
}


@pytest.fixture
def session():
    engine = make_test_engine()
    SQLModel.metadata.create_all(engine)
    with Session(engine) as session:
        yield session
    SQLModel.metadata.drop_all(engine)


@pytest.fixture
def user(session):
    return _add(session, User(username="eater", hashed_password="x", weight=70.0))


def _add(session, row):
    session.add(row)
    session.commit()
    session.refresh(row)
    return row


def _food(session, name, nutrition=(150, 5, 25, 3), **fields):
    calories, protein, carbs, fat = nutrition
    return _add(
        session,
        FoodItem(
            name=name,
            calories_per_100g=calories,
            protein_per_100g=protein,
            carbs_per_100g=carbs,
            fat_per_100g=fat,
            **fields,
        ),
    )


def _seed(session, *extra):
    for name, nutrition in SEED.items():
        _food(session, name, nutrition)
    for name, nutrition in extra:
        _food(session, name, nutrition)


def _eat(session, user, day, meal_type, calories=0, food=None):
    meal = _add(
        session,
        Meal(user_id=user.id, date=day, meal_type=meal_type,
             calories=calories, protein=0, carbs=0, fat=0),
    )
    if food is not None:
        _add(
            session,
            MealItem(meal_id=meal.id, food_id=food.id, quantity=100, unit="g",
                     gram_weight=100, calories=calories, protein=0, carbs=0, fat=0),
        )


def _suggest(session, user, day=START):
    return get_recommendation(session, user, today=day, rec_type="meal")


def _names(session, user, day=START):
    return tuple(i.name for i in _suggest(session, user, day).items)


def _days(count):
    return [START + timedelta(days=n) for n in range(count)]


def test_every_combination_of_foods_comes_round(session, user):
    _seed(session, ("Apple", (52, 0.3, 14, 0.2)))

    breakfasts = [frozenset(_names(session, user, day)) for day in _days(8)]

    # 2 fruits × (yogurt or egg)
    assert len(set(breakfasts)) == 4
    assert all(a != b for a, b in zip(breakfasts, breakfasts[1:]))


def test_suggestion_is_stable_within_a_day(session, user):
    _seed(session)
    assert _names(session, user) == _names(session, user)


def test_foods_eaten_today_are_not_suggested_again(session, user):
    _seed(session)
    chicken = session.get(FoodItem, 3)
    assert chicken.name == "Chicken Breast"
    for day in _days(4):
        _eat(session, user, day, "breakfast", 300)
        _eat(session, user, day, "lunch", 400, food=chicken)

        suggestion = _suggest(session, user, day)

        assert suggestion.meal_type == "dinner"
        assert "Chicken Breast" not in [i.name for i in suggestion.items]


def test_portions_fit_the_calories_left(session, user):
    _seed(session, ("Goat Cheese", (364, 22, 0, 30)))
    for eaten, day in zip((1000, 1500, 1900, 2100), _days(4)):
        _eat(session, user, day, "breakfast", eaten)
        _eat(session, user, day, "lunch", 1)
        target = 2450
        suggestion = _suggest(session, user, day)
        calories = sum(i.calories for i in suggestion.items)

        assert 0 < calories <= target - eaten
        # When there is room for only one food, it is the protein.
        assert suggestion.items[0].name in ("Chicken Breast", "Salmon Fillet")


def test_look_alike_names_get_no_role(session, user):
    _seed(
        session,
        ("Oat Milk", (47, 1, 7, 1.5)),
        ("Goat Cheese", (364, 22, 0, 30)),
        ("Eggplant, raw", (25, 1, 6, 0.2)),
        ("Fish Oil", (900, 0, 0, 100)),
        ("Egg Noodles", (138, 4.5, 25, 2)),
    )
    seen = set()
    for day in _days(12):
        seen.update(_names(session, user, day))
        _eat(session, user, day, "breakfast", 300)
        seen.update(_names(session, user, day))

    assert seen.isdisjoint({"Oat Milk", "Goat Cheese", "Eggplant, raw", "Fish Oil"})
    assert {"Egg Noodles", "Chicken Breast", "Salmon Fillet"} <= seen


def _recipe(session, user, name, *ingredients):
    recipe = _food(session, name, (170, 5, 28, 4), kind="recipe", user_id=user.id)
    _add(session, Recipe(food_id=recipe.id, servings=4))
    _add(
        session,
        FoodPortion(food_id=recipe.id, user_id=user.id, name="1 serving",
                    quantity=1, unit="serving", gram_weight=350),
    )
    for food in ingredients:
        _add(
            session,
            RecipeIngredient(recipe_food_id=recipe.id, ingredient_food_id=food.id,
                             quantity=100, unit="g", gram_weight=100),
        )
    return recipe


def test_own_recipes_are_offered_by_the_serving(session, user):
    _seed(session)
    _recipe(session, user, "Jollof")
    assert all("Jollof" not in _names(session, user, day) for day in _days(4))

    lunches = []
    for day in _days(8):
        _eat(session, user, day, "breakfast", 300)
        lunches.append(_suggest(session, user, day))

    jollof = [s for s in lunches if s.items[0].name == "Jollof"]
    assert len(jollof) == 4
    assert all("1 serving" in s.items[0].description for s in jollof)
    # Both proteins still get their turn on the other days.
    others = {i.name for s in lunches if s not in jollof for i in s.items}
    assert {"Chicken Breast", "Salmon Fillet"} <= others


def test_own_custom_food_is_offered_at_the_meal_it_is_eaten_at(session, user):
    _seed(session)
    akara = _food(session, "Akara", kind="custom", user_id=user.id)
    week = _days(6)
    assert all("Akara" not in _names(session, user, day) for day in week)

    _eat(session, user, START - timedelta(days=3), "breakfast", 300, food=akara)

    assert any("Akara" in _names(session, user, day) for day in week)


def test_other_users_foods_are_never_suggested(session, user):
    _seed(session)
    other = _add(session, User(username="other", hashed_password="x", weight=70.0))
    _recipe(session, other, "Secret Stew")
    for day in _days(4):
        _eat(session, user, day, "breakfast", 300)
        assert "Secret Stew" not in _names(session, user, day)


def test_recipe_is_skipped_when_an_ingredient_breaks_the_diet(session, user):
    _seed(session)
    beef = _food(session, "Beef", (250, 26, 0, 15))
    _recipe(session, user, "Sunday Special", beef)
    _add(session, UserGoal(user_id=user.id, goal_type="maintain_weight",
                           dietary_preference="vegetarian"))
    for day in _days(4):
        _eat(session, user, day, "breakfast", 300)
        assert "Sunday Special" not in _names(session, user, day)
