from datetime import date as Date, datetime, timezone

from sqlalchemy import UniqueConstraint
from sqlmodel import Field, SQLModel


def utc_now() -> datetime:
    return datetime.now(timezone.utc)


class User(SQLModel, table=True):
    id: int | None = Field(default=None, primary_key=True)

    # Usernames need to be unique at the database level.
    # The index also makes authentication lookups efficient.
    username: str = Field(
        index=True,
        unique=True,
        min_length=3,
        max_length=50,
    )

    hashed_password: str

    # These are the user's current measurements.
    # Historical weight changes are stored separately in WeightLog.
    weight: float | None = Field(default=None)
    height: float | None = Field(default=None)

    birthdate: Date | None = None

    created_at: datetime = Field(
        default_factory=utc_now
    )

    # Soft deletion allows us to retain historical records without
    # physically deleting the user and all related data.
    deleted_at: datetime | None = None


class DailySummary(SQLModel, table=True):
    """
    Cached daily calorie summary for a user.

    The summary is derived from Meal and Exercise records rather than
    being supplied by the client.

    There should only ever be one active summary for a given user/date.
    """

    __table_args__ = (
        UniqueConstraint(
            "user_id",
            "date",
            name="uq_daily_summary_user_date",
        ),
    )

    id: int | None = Field(default=None, primary_key=True)

    user_id: int = Field(
        foreign_key="user.id",
        index=True,
    )

    date: Date = Field(index=True)

    calories_in: int = Field(ge=0)
    calories_out: int = Field(ge=0)
    net_calories: int

    deleted_at: datetime | None = None


class Habit(SQLModel, table=True):
    id: int | None = Field(default=None, primary_key=True)

    user_id: int = Field(
        foreign_key="user.id",
        index=True,
    )

    name: str = Field(
        min_length=1,
        max_length=100,
    )

    description: str | None = Field(
        default=None,
        max_length=500,
    )

    # Hex color string, e.g. "#10B981".
    # Assigned from a palette on creation; editable by the user.
    color: str = Field(
        default="#6366F1",
        max_length=9,
    )

    # How many completions are required per ISO week (1–7).
    # 7 = daily habit. 3 = three times a week.
    target_per_week: int = Field(
        default=7,
        ge=1,
        le=7,
    )

    # Kept for backward compatibility but superseded by target_per_week.
    frequency: str = Field(
        default="daily",
        max_length=20,
    )

    created_at: datetime = Field(
        default_factory=utc_now
    )

    is_archived: bool = Field(
        default=False,
    )

    archived_at: datetime | None = None

    deleted_at: datetime | None = None


class HabitLog(SQLModel, table=True):
    """
    Records whether a habit was completed on a particular date.

    A habit should have at most one log for a given date.
    """

    __table_args__ = (
        UniqueConstraint(
            "habit_id",
            "date",
            name="uq_habit_log_habit_date",
        ),
    )

    id: int | None = Field(default=None, primary_key=True)

    habit_id: int = Field(
        foreign_key="habit.id",
        index=True,
    )

    user_id: int = Field(
        foreign_key="user.id",
        index=True,
    )

    date: Date = Field(index=True)

    completed: bool


class WeightLog(SQLModel, table=True):
    """
    Historical record of the user's weight.

    The User.weight field represents the user's current/latest weight,
    while this table preserves the historical measurements.
    """

    __table_args__ = (
        UniqueConstraint(
            "user_id",
            "date",
            name="uq_weight_log_user_date",
        ),
    )

    id: int | None = Field(default=None, primary_key=True)

    user_id: int = Field(
        foreign_key="user.id",
        index=True,
    )

    date: Date = Field(index=True)

    weight: float = Field(gt=0)


class FoodItem(SQLModel, table=True):
    """
    Canonical food record used by the application.

    Nutrition is normalized to a 100g basis. This allows the same food
    to be used with different portions and quantities.

    Example:

        Banana
        calories_per_100g = 89
        protein_per_100g = 1.09
        carbs_per_100g = 22.84
        fat_per_100g = 0.33

    FoodPortion then provides human-friendly measurements such as:

        1 medium banana -> 118g
    """

    id: int | None = Field(default=None, primary_key=True)

    name: str = Field(
        index=True,
        min_length=1,
        max_length=255,
    )

    # USDA FoodData Central ID.
    #
    # Unique because importing the same USDA food twice should not
    # create duplicate FoodItem records.
    #
    # Nullable so that custom foods can be supported later.
    usda_fdc_id: int | None = Field(
        default=None,
        index=True,
        unique=True,
    )

    # Examples:
    # Foundation
    # Branded
    # SR Legacy
    # FNDDS
    usda_data_type: str | None = Field(
        default=None,
        max_length=50,
    )

    # All nutritional values are stored per 100 grams.
    calories_per_100g: float = Field(
        ge=0,
    )

    protein_per_100g: float = Field(
        ge=0,
    )

    carbs_per_100g: float = Field(
        ge=0,
    )

    fat_per_100g: float = Field(
        ge=0,
    )

    # For the MVP, our nutritional calculations are gram-based.
    base_unit: str = Field(
        default="g",
        max_length=10,
    )

    created_at: datetime = Field(
        default_factory=utc_now
    )

    updated_at: datetime = Field(
        default_factory=utc_now
    )

    deleted_at: datetime | None = None


    # NULL = shared catalog food; otherwise private to that user.
    user_id: int | None = Field(
        default=None,
        foreign_key="user.id",
        index=True,
    )

    # "catalog" (USDA/seed), "custom", "recipe" or "quick".
    kind: str = Field(
        default="catalog",
        max_length=10,
    )


class FoodPortion(SQLModel, table=True):
    """
    Human-friendly measurement for a FoodItem.

    Examples:

        1 large egg -> 50g
        1 medium banana -> 118g
        1 cup cooked rice -> 158g

    gram_weight is the conversion bridge between the portion and the
    FoodItem's normalized per-100g nutritional values.
    """

    id: int | None = Field(default=None, primary_key=True)

    food_id: int = Field(
        foreign_key="fooditem.id",
        index=True,
    )

    # Example: "1 large egg", "1 cup", "1 medium banana".
    name: str = Field(
        min_length=1,
        max_length=100,
    )

    # Number represented by this portion.
    #
    # Usually 1 for "1 egg" or "1 cup", but can also represent other
    # quantities supplied by USDA.
    quantity: float = Field(gt=0)

    # Human-readable unit: egg, cup, banana, tbsp, g, etc.
    unit: str = Field(
        min_length=1,
        max_length=30,
    )

    # Weight of the portion in grams.
    gram_weight: float = Field(gt=0)

    # Original USDA measurement unit, where applicable.
    usda_measure_unit: str | None = Field(
        default=None,
        max_length=30,
    )


    # Soft delete, so meals logged with this portion stay editable.
    deleted_at: datetime | None = None

    # NULL = shared portion; otherwise a personal portion for that user.
    user_id: int | None = Field(
        default=None,
        foreign_key="user.id",
        index=True,
    )


class Recipe(SQLModel, table=True):
    """Recipe metadata for a FoodItem with kind == "recipe"."""

    food_id: int = Field(primary_key=True, foreign_key="fooditem.id")

    servings: float = Field(gt=0)

    cooked_weight_g: float | None = Field(default=None, gt=0)


class RecipeIngredient(SQLModel, table=True):
    """One ingredient line of a recipe, with its resolved gram weight."""

    id: int | None = Field(default=None, primary_key=True)

    recipe_food_id: int = Field(foreign_key="fooditem.id", index=True)

    ingredient_food_id: int = Field(foreign_key="fooditem.id")

    portion_id: int | None = None

    quantity: float = Field(gt=0)

    unit: str

    gram_weight: float = Field(gt=0)


class Meal(SQLModel, table=True):
    """
    A meal containing one or more MealItems.

    Nutrition totals are calculated by the backend and stored here as
    a snapshot of the meal at the time it was logged.
    """

    id: int | None = Field(default=None, primary_key=True)

    user_id: int = Field(
        foreign_key="user.id",
        index=True,
    )

    date: Date = Field(index=True)

    meal_type: str = Field(
        default="snack",
        max_length=20,
        description="Type of meal: breakfast, lunch, dinner, snack",
    )

    calories: float = Field(ge=0)
    protein: float = Field(ge=0)
    carbs: float = Field(ge=0)
    fat: float = Field(ge=0)

    created_at: datetime = Field(
        default_factory=utc_now
    )

    deleted_at: datetime | None = None


class MealItem(SQLModel, table=True):
    """
    A food consumed as part of a Meal.

    The client selects a FoodItem and optionally a FoodPortion.
    The backend resolves the quantity to grams and calculates nutrition.

    Nutrition is snapshotted here so that historical meals do not
    change if USDA later updates the FoodItem's nutritional values.
    """

    id: int | None = Field(default=None, primary_key=True)

    meal_id: int = Field(
        foreign_key="meal.id",
        index=True,
    )

    food_id: int = Field(
        foreign_key="fooditem.id",
        index=True,
    )

    # Optional portion selected by the user.
    #
    # Example:
    #   food_id = banana
    #   portion_id = medium banana
    #   quantity = 2
    #
    # If portion_id is null, the quantity is interpreted directly
    # according to unit (currently primarily grams).
    portion_id: int | None = Field(
        default=None,
        foreign_key="foodportion.id",
        index=True,
    )

    quantity: float = Field(gt=0)

    unit: str = Field(
        min_length=1,
        max_length=30,
    )

    # Final amount used in the nutritional calculation.
    gram_weight: float = Field(gt=0)

    calories: float = Field(ge=0)
    protein: float = Field(ge=0)
    carbs: float = Field(ge=0)
    fat: float = Field(ge=0)

    deleted_at: datetime | None = None


class ExerciseCatalogItem(SQLModel, table=True):
    """
    Catalog of standard and custom exercises with default MET values.
    """

    id: int | None = Field(default=None, primary_key=True)

    name: str = Field(
        min_length=1,
        max_length=100,
        index=True,
    )

    category: str = Field(
        default="cardio",
        max_length=50,
        index=True,
    )

    default_met: float = Field(
        default=5.0,
        ge=0,
    )

    description: str | None = Field(
        default=None,
        max_length=500,
    )

    equipment: str = Field(
        default="bodyweight",
        max_length=60,
    )

    level: str = Field(
        default="intermediate",
        max_length=15,
    )

    is_custom: bool = Field(
        default=False,
    )

    user_id: int | None = Field(
        default=None,
        foreign_key="user.id",
        index=True,
    )

    created_at: datetime = Field(
        default_factory=utc_now,
    )

    deleted_at: datetime | None = None


class ExerciseMuscleMapping(SQLModel, table=True):
    """
    Maps an exercise catalog item to the muscle groups it trains.

    One exercise can have multiple mappings (e.g. bench press trains
    chest as primary, triceps and shoulders as secondary).

    The 'role' column distinguishes primary from secondary muscles,
    enabling future contribution weighting without schema changes.
    """

    __table_args__ = (
        UniqueConstraint(
            "exercise_catalog_id",
            "muscle_group",
            name="uq_muscle_mapping_exercise_muscle",
        ),
    )

    id: int | None = Field(default=None, primary_key=True)

    exercise_catalog_id: int = Field(
        foreign_key="exercisecatalogitem.id",
        index=True,
    )

    # Supported muscle groups:
    # chest, back, shoulders, biceps, triceps, forearms,
    # quadriceps, hamstrings, glutes, calves, abs_core
    muscle_group: str = Field(
        max_length=50,
        index=True,
    )

    # 'primary' or 'secondary' — determines contribution weight
    role: str = Field(
        default="primary",
        max_length=20,
    )

    # Movement pattern classification for split-aware recommendations.
    # Values: horizontal_push, vertical_push, horizontal_pull,
    #         vertical_pull, squat, hinge, lunge, carry, isolation,
    #         core, cardio, mobility, other
    movement_pattern: str | None = Field(
        default=None,
        max_length=50,
    )


class WorkoutSession(SQLModel, table=True):
    """
    Groups exercises belonging to the same workout.

    Exercises logged without an explicit session are still usable;
    the system falls back to date-based grouping.  This model enables
    explicit start/complete/abandon semantics once the frontend
    supports them.

    Possible status values:
        active     — session in progress
        completed  — user marked the workout as done
        abandoned  — user cancelled / did not finish
    """

    id: int | None = Field(default=None, primary_key=True)

    user_id: int = Field(
        foreign_key="user.id",
        index=True,
    )

    date: Date = Field(index=True)

    started_at: datetime | None = Field(default=None)
    completed_at: datetime | None = Field(default=None)

    status: str = Field(
        default="active",
        max_length=20,
    )

    notes: str | None = Field(default=None, max_length=500)

    created_at: datetime = Field(default_factory=utc_now)


class Exercise(SQLModel, table=True):
    """
    A logged exercise session.

    Supports both strength workouts (sets, reps, weight_kg) and
    cardio/endurance (duration_minutes, distance_km, intensity).
    """

    id: int | None = Field(default=None, primary_key=True)

    user_id: int = Field(
        foreign_key="user.id",
        index=True,
    )

    date: Date = Field(index=True)

    exercise_catalog_id: int | None = Field(
        default=None,
        foreign_key="exercisecatalogitem.id",
        index=True,
    )

    name: str = Field(
        min_length=1,
        max_length=100,
    )

    category: str = Field(
        default="other",
        max_length=50,
    )

    sets: int | None = Field(
        default=None,
        ge=0,
    )

    reps: int | None = Field(
        default=None,
        ge=0,
    )

    weight_kg: float | None = Field(
        default=None,
        ge=0,
    )

    duration_minutes: int | None = Field(
        default=None,
        gt=0,
    )

    distance_km: float | None = Field(
        default=None,
        ge=0,
    )

    intensity: str | None = Field(
        default="moderate",
        max_length=20,
    )

    # Perceived effort rating (1-5 scale) for resistance training:
    # 1 = Very Easy, 2 = Easy, 3 = Moderate, 4 = Hard, 5 = Extremely Hard.
    # None means unknown (unspecified, or historical record prior to effort_rating).
    effort_rating: int | None = Field(
        default=None,
        ge=1,
        le=5,
    )

    # Optional link to a WorkoutSession for explicit grouping.
    # If null, the system falls back to date-based grouping.
    workout_session_id: int | None = Field(
        default=None,
        foreign_key="workoutsession.id",
        index=True,
    )

    calories_burned_per_minute: float = Field(
        default=5.0,
        ge=0,
    )

    calories_burned: float = Field(
        default=0.0,
        ge=0,
    )

    created_at: datetime = Field(
        default_factory=utc_now
    )

    deleted_at: datetime | None = None


class UserGoal(SQLModel, table=True):
    """
    Fitness goal and profile metadata for a user.

    One record per user (upserted). All fields are optional so that
    existing users are not disrupted and the onboarding can be
    completed incrementally.
    """

    __tablename__ = "usergoal"

    id: int | None = Field(default=None, primary_key=True)

    user_id: int = Field(
        foreign_key="user.id",
        index=True,
        unique=True,
    )

    # ── Fitness goal ──────────────────────────────────────────────
    # lose_weight | gain_weight | build_muscle | maintain_weight
    # | improve_fitness | improve_endurance | get_stronger
    goal_type: str | None = Field(default=None, max_length=50)

    target_weight: float | None = Field(default=None, gt=0)
    target_date: Date | None = Field(default=None)

    # ── Activity level ─────────────────────────────────────────────
    # sedentary | lightly_active | moderately_active
    # | very_active | extremely_active
    activity_level: str | None = Field(default=None, max_length=50)

    # ── Training details ─────────────────────────────────────────
    # Days per week the user plans to train (1–7)
    training_days_per_week: int | None = Field(default=None, ge=1, le=7)

    # beginner | intermediate | advanced
    training_experience: str | None = Field(default=None, max_length=50)

    # Comma-separated list of available equipment, e.g.
    # "barbell,dumbbell,bodyweight" or "none"
    available_equipment: str | None = Field(default=None, max_length=200)

    # ── Nutrition preferences ──────────────────────────────────────
    # omnivore | vegetarian | vegan | pescatarian | other
    dietary_preference: str | None = Field(default=None, max_length=50)

    # Free-form list the user avoids, e.g. "gluten,dairy"
    foods_to_avoid: str | None = Field(default=None, max_length=300)

    created_at: datetime = Field(default_factory=utc_now)
    updated_at: datetime = Field(default_factory=utc_now)