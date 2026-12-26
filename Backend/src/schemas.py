from datetime import date, date as Date, datetime, timezone
from typing import Annotated, Literal

from pydantic import AfterValidator, BaseModel, ConfigDict, Field, field_validator, model_validator

from src.exercise_catalog_data import EQUIPMENT, LEVELS, MUSCLE_GROUPS


# ============================================================
# AUTH / USER
# ============================================================


class UserCreate(BaseModel):
    """Input required to create a new user."""

    username: str = Field(
        min_length=3,
        max_length=50,
    )

    password: str = Field(
        min_length=8,
        max_length=128,
    )

    weight: float | None = Field(default=None, gt=0)
    height: float | None = Field(default=None, gt=0)

    birthdate: date | None = None



class UserAuth(BaseModel):
    """Credentials supplied during login."""

    username: str = Field(
        min_length=1,
        max_length=50,
    )

    password: str = Field(
        min_length=1,
        max_length=128,
    )


class UserOut(BaseModel):
    """Public representation of the authenticated user."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    username: str
    weight: float | None = None
    height: float | None = None
    birthdate: date | None = None
    age: int | None = None


class Token(BaseModel):
    """JWT authentication response."""

    access_token: str
    token_type: str


class UserMeasurementsUpdate(BaseModel):
    """Input for updating user weight, height, and birthdate measurements."""

    weight: float | None = Field(default=None, gt=0, le=500)
    height: float | None = Field(default=None, gt=0, le=300)
    birthdate: date | None = None


# ============================================================
# FOODS
# ============================================================


class FoodSearchResult(BaseModel):
    """
    Simplified representation of a USDA search result.

    We deliberately don't expose the entire USDA response to Flutter.
    The USDA API remains an implementation detail of our backend.
    """

    fdc_id: int
    name: str
    data_type: str | None = None


class FoodPortionOut(BaseModel):
    """A human-friendly serving size for a FoodItem."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    name: str
    quantity: float
    unit: str
    gram_weight: float
    usda_measure_unit: str | None


class FoodItemOut(BaseModel):
    """Food stored in our local database."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    name: str

    usda_fdc_id: int | None
    usda_data_type: str | None

    calories_per_100g: float
    protein_per_100g: float
    carbs_per_100g: float
    fat_per_100g: float

    base_unit: str
    kind: str = "catalog"
    avoided: bool = False

    portions: list[FoodPortionOut] = Field(
        default_factory=list
    )


class RecentFoodOut(BaseModel):
    """A food the user logs often, with the amount they had last time."""

    food: FoodItemOut
    quantity: float
    unit: str
    portion_id: int | None = None


class CustomFoodCreate(BaseModel):
    name: str = Field(min_length=1, max_length=255)
    basis: Literal["serving", "per_100g"] = "serving"
    serving_grams: float = Field(default=100, gt=0, le=5000)
    serving_name: str = Field(default="serving", min_length=1, max_length=30)
    calories: float = Field(ge=0, le=10000)
    protein: float = Field(default=0, ge=0)
    carbs: float = Field(default=0, ge=0)
    fat: float = Field(default=0, ge=0)

    @field_validator("name", "serving_name")
    @classmethod
    def _strip(cls, value: str) -> str:
        val = value.strip()
        if not val:
            raise ValueError("Field cannot be blank.")
        return val


class PersonalPortionCreate(BaseModel):
    name: str = Field(min_length=1, max_length=60)
    grams: float = Field(gt=0, le=5000)
    quantity: float = Field(default=1, gt=0)

    @field_validator("name")
    @classmethod
    def _strip(cls, value: str) -> str:
        val = value.strip()
        if not val:
            raise ValueError("Portion name cannot be blank.")
        return val


class CustomFoodUpdate(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=255)
    basis: Literal["serving", "per_100g"] | None = None
    serving_grams: float | None = Field(default=None, gt=0, le=5000)
    serving_name: str | None = Field(default=None, min_length=1, max_length=30)
    calories: float | None = Field(default=None, ge=0, le=10000)
    protein: float | None = Field(default=None, ge=0)
    carbs: float | None = Field(default=None, ge=0)
    fat: float | None = Field(default=None, ge=0)

    @field_validator("name", "serving_name")
    @classmethod
    def _strip_optional(cls, value: str | None) -> str | None:
        if value is None:
            return None
        val = value.strip()
        if not val:
            raise ValueError("Field cannot be blank.")
        return val


# ============================================================
# MEALS
# ============================================================


class MealItemCreate(BaseModel):
    """
    A food consumed as part of a meal.

    There are two supported input modes.

    1. Food portion:

        {
            "food_id": 15,
            "portion_id": 4,
            "quantity": 2
        }

        If portion 4 represents 118g, this means:
            2 × 118g = 236g

    2. Direct grams:

        {
            "food_id": 15,
            "quantity": 150,
            "unit": "g"
        }

    The service layer is responsible for resolving the actual
    gram weight and calculating the nutrition.
    """

    food_id: int = Field(gt=0)

    quantity: float = Field(
        gt=0,
        le=100000,
    )

    portion_id: int | None = Field(
        default=None,
        gt=0,
    )

    unit: str | None = Field(
        default=None,
        min_length=1,
        max_length=30,
    )

    @field_validator("unit")
    @classmethod
    def normalize_unit(cls, value: str | None) -> str | None:
        """Normalize units before they reach the service layer."""

        if value is None:
            return None

        return value.strip().lower()


class MealCreate(BaseModel):
    """Input required to create a meal."""

    date: date
    meal_type: str = Field(
        default="snack",
        description="Type of meal: breakfast, lunch, dinner, snack",
    )
    items: list[MealItemCreate] = Field(
        min_length=1,
        max_length=100,
    )

    @field_validator("meal_type")
    @classmethod
    def validate_meal_type(cls, value: str) -> str:
        val = value.strip().lower()
        if val not in ("breakfast", "lunch", "dinner", "snack"):
            return "snack"
        return val


class MealUpdate(BaseModel):
    """Input required to update a saved meal and recalculate its totals."""

    date: Date | None = None
    meal_type: str | None = None
    items: list[MealItemCreate] = Field(
        min_length=1,
        max_length=100,
    )

    @field_validator("meal_type")
    @classmethod
    def validate_meal_type(cls, value: str | None) -> str | None:
        if value is None:
            return None
        val = value.strip().lower()
        if val not in ("breakfast", "lunch", "dinner", "snack"):
            return "snack"
        return val


class QuickMealCreate(BaseModel):
    date: date
    meal_type: str = Field(default="snack")
    name: str = Field(min_length=1, max_length=80)
    calories: float = Field(ge=0, le=10000)
    protein: float = Field(default=0, ge=0)
    carbs: float = Field(default=0, ge=0)
    fat: float = Field(default=0, ge=0)

    @field_validator("name")
    @classmethod
    def _strip_name(cls, value: str) -> str:
        val = value.strip()
        if not val:
            raise ValueError("Name cannot be blank.")
        return val

    @field_validator("meal_type")
    @classmethod
    def _validate_meal_type(cls, value: str) -> str:
        val = value.strip().lower()
        if val not in ("breakfast", "lunch", "dinner", "snack"):
            return "snack"
        return val


class MealCaloriesOverride(BaseModel):
    """
    Allows the user to override the calculated meal calorie total.

    This does not alter the underlying FoodItem or MealItem nutrition.
    It only changes the Meal's calorie total.
    """

    override_calories: float = Field(
        ge=0,
        le=1_000_000,
    )


class MealItemOut(BaseModel):
    """Stored nutritional snapshot of a meal item."""

    model_config = ConfigDict(from_attributes=True)

    id: int

    food_id: int
    food_name: str = ""
    food_kind: str = "catalog"
    portion_id: int | None = None
    portion_name: str | None = None

    quantity: float
    unit: str

    gram_weight: float

    calories: float
    protein: float
    carbs: float
    fat: float


class MealOut(BaseModel):
    """Complete meal including its food items."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    date: date
    meal_type: str = "snack"
    calories: float
    protein: float
    carbs: float
    fat: float

    created_at: datetime

    items: list[MealItemOut] = Field(
        default_factory=list
    )


# ============================================================
# HABITS
# ============================================================

# Default palette — 8 distinct colours that work well as arc segments.
HABIT_COLOR_PALETTE = [
    "#6366F1",  # indigo
    "#10B981",  # emerald
    "#F59E0B",  # amber
    "#EF4444",  # red
    "#3B82F6",  # blue
    "#EC4899",  # pink
    "#8B5CF6",  # violet
    "#14B8A6",  # teal
]


class HabitCreate(BaseModel):
    """Input required to create a habit."""

    name: str = Field(
        min_length=1,
        max_length=100,
    )

    description: str | None = Field(
        default=None,
        max_length=500,
    )

    # Hex color; if omitted the backend assigns from the palette.
    color: str | None = Field(
        default=None,
        max_length=9,
    )

    # Times-per-week target (1–7, default 7 = daily).
    target_per_week: int = Field(
        default=7,
        ge=1,
        le=7,
    )


class HabitUpdate(BaseModel):
    """Partial update for an existing habit."""

    name: str | None = Field(
        default=None,
        min_length=1,
        max_length=100,
    )

    description: str | None = Field(
        default=None,
        max_length=500,
    )

    color: str | None = Field(
        default=None,
        max_length=9,
    )

    target_per_week: int | None = Field(
        default=None,
        ge=1,
        le=7,
    )

    is_archived: bool | None = None


class HabitLogCreate(BaseModel):
    """Input for marking a habit as completed/not completed."""

    date: date
    completed: bool = True


class HabitOut(BaseModel):
    """Public representation of a user's habit."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    name: str
    description: str | None
    frequency: str
    color: str
    target_per_week: int
    # Date portion of created_at — used by clients to hide pre-creation days.
    created_at: datetime
    is_archived: bool = False
    archived_at: datetime | None = None


class HabitLogOut(BaseModel):
    """Public representation of a habit log entry."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    habit_id: int
    date: date
    completed: bool


class HabitWithLogsOut(BaseModel):
    """Habit plus its last 35 days of log entries (for calendar rendering)."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    name: str
    description: str | None
    frequency: str
    color: str
    target_per_week: int
    # Date portion of created_at — used by clients to hide pre-creation days.
    created_at: datetime
    is_archived: bool = False
    archived_at: datetime | None = None
    # All log entries for the last 35 days, ordered by date ascending.
    logs: list[HabitLogOut] = Field(default_factory=list)


class HabitActivityDay(BaseModel):
    """
    Per-date summary of habit activity used to render activity rings
    on the home-page calendar.

    completed_habit_ids  — IDs of habits completed on this date.
    pending_habit_ids    — IDs of habits that are eligible but not yet done.
    """

    date: date
    completed_habit_ids: list[int] = Field(default_factory=list)
    pending_habit_ids: list[int] = Field(default_factory=list)




# ============================================================
# WEIGHT
# ============================================================


class WeightLogCreate(BaseModel):
    """Input for recording a weight measurement."""

    date: date

    weight: float = Field(
        gt=0,
        le=500,
    )


class WeightLogOut(BaseModel):
    """Public representation of a weight log."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    date: date
    weight: float


# ============================================================
# EXERCISE
# ============================================================


class ExerciseMuscleMappingOut(BaseModel):
    """Muscle mapping for a catalog exercise."""

    model_config = ConfigDict(from_attributes=True)

    muscle_group: str
    role: str  # "primary" | "secondary"
    movement_pattern: str | None = None


class ExerciseCatalogItemOut(BaseModel):
    """Standard or custom exercise definition in the catalog."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    name: str
    category: str
    default_met: float
    description: str | None = None
    equipment: str = "bodyweight"
    level: str = "intermediate"
    is_custom: bool = False
    muscles: list[ExerciseMuscleMappingOut] = []


class CustomExerciseMuscleInput(BaseModel):
    muscle_group: str
    role: Literal["primary", "secondary"] = "primary"

    @field_validator("muscle_group")
    @classmethod
    def _validate_group(cls, value: str) -> str:
        val = value.strip().lower()
        if val not in MUSCLE_GROUPS:
            raise ValueError(f"Unknown muscle group: {value}")
        return val


def _validate_equipment_str(value: str) -> str:
    tokens = [t.strip().lower() for t in value.split("|") if t.strip()]
    if not tokens:
        raise ValueError("Equipment cannot be empty.")
    vocab = set(EQUIPMENT)
    for t in tokens:
        if t not in vocab:
            raise ValueError(f"Invalid equipment token: {t}")
    return "|".join(tokens)


def _validate_level_str(value: str) -> str:
    val = value.strip().lower()
    if val not in LEVELS:
        raise ValueError(f"Invalid level: {value}")
    return val


def _validate_unique_muscles(
    muscles: list[CustomExerciseMuscleInput],
) -> list[CustomExerciseMuscleInput]:
    if len(muscles) > 6:
        raise ValueError("At most 6 muscle mappings are allowed.")
    seen: set[str] = set()
    for m in muscles:
        if m.muscle_group in seen:
            raise ValueError(f"Duplicate muscle group: {m.muscle_group}")
        seen.add(m.muscle_group)
    return muscles


class CustomExerciseCreate(BaseModel):
    name: str = Field(min_length=1, max_length=100)
    category: Literal["strength", "cardio", "flexibility"]
    met: float | None = Field(default=None, ge=0.8, le=20.0)
    equipment: str = "bodyweight"
    level: str = "intermediate"
    description: str | None = Field(default=None, max_length=500)
    muscles: list[CustomExerciseMuscleInput] = Field(default_factory=list, max_length=6)

    @field_validator("name")
    @classmethod
    def _strip_name(cls, value: str) -> str:
        val = value.strip()
        if not val:
            raise ValueError("Exercise name cannot be blank.")
        return val

    @field_validator("equipment")
    @classmethod
    def _check_equip(cls, value: str) -> str:
        return _validate_equipment_str(value)

    @field_validator("level")
    @classmethod
    def _check_level(cls, value: str) -> str:
        return _validate_level_str(value)

    @field_validator("muscles")
    @classmethod
    def _check_muscles(
        cls, value: list[CustomExerciseMuscleInput]
    ) -> list[CustomExerciseMuscleInput]:
        return _validate_unique_muscles(value)

    @model_validator(mode="after")
    def _check_category_muscles(self):
        if self.category == "strength":
            if not any(m.role == "primary" for m in self.muscles):
                raise ValueError(
                    "Strength exercises require at least one primary muscle group."
                )
        else:
            if self.muscles:
                raise ValueError(
                    "Cardio and flexibility exercises cannot have muscle mappings."
                )
        return self


class CustomExerciseUpdate(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=100)
    category: Literal["strength", "cardio", "flexibility"] | None = None
    met: float | None = Field(default=None, ge=0.8, le=20.0)
    equipment: str | None = None
    level: str | None = None
    description: str | None = Field(default=None, max_length=500)
    muscles: list[CustomExerciseMuscleInput] | None = Field(default=None, max_length=6)

    @field_validator("name")
    @classmethod
    def _strip_name(cls, value: str | None) -> str | None:
        if value is not None:
            val = value.strip()
            if not val:
                raise ValueError("Exercise name cannot be blank.")
            return val
        return value

    @field_validator("equipment")
    @classmethod
    def _check_equip(cls, value: str | None) -> str | None:
        if value is not None:
            return _validate_equipment_str(value)
        return value

    @field_validator("level")
    @classmethod
    def _check_level(cls, value: str | None) -> str | None:
        if value is not None:
            return _validate_level_str(value)
        return value

    @field_validator("muscles")
    @classmethod
    def _check_muscles(
        cls, value: list[CustomExerciseMuscleInput] | None
    ) -> list[CustomExerciseMuscleInput] | None:
        if value is not None:
            return _validate_unique_muscles(value)
        return value


class ExerciseLogCreate(BaseModel):
    """
    Input for recording exercise.

    Supports strength workouts (sets, reps, weight) and cardio
    (duration, distance, intensity).
    """

    date: date

    name: str = Field(
        min_length=1,
        max_length=100,
    )

    category: str = Field(
        default="other",
        max_length=50,
    )

    exercise_catalog_id: int | None = None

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

    effort_rating: int | None = Field(
        default=None,
        ge=1,
        le=5,
        description=(
            "Perceived effort rating (1-5): "
            "1=Very Easy, 2=Easy, 3=Moderate, 4=Hard, 5=Extremely Hard. "
            "None means unknown."
        ),
    )

    workout_session_id: int | None = None

    @field_validator("name")
    @classmethod
    def normalize_name(cls, value: str) -> str:
        return value.strip()


class ExerciseLogUpdate(BaseModel):
    """Input for updating an existing exercise log."""

    date: Date | None = None
    name: str | None = Field(default=None, min_length=1, max_length=100)
    category: str | None = Field(default=None, max_length=50)
    exercise_catalog_id: int | None = None
    sets: int | None = Field(default=None, ge=0)
    reps: int | None = Field(default=None, ge=0)
    weight_kg: float | None = Field(default=None, ge=0)
    duration_minutes: int | None = Field(default=None, gt=0)
    distance_km: float | None = Field(default=None, ge=0)
    intensity: str | None = Field(default=None, max_length=20)
    effort_rating: int | None = Field(default=None, ge=1, le=5)
    workout_session_id: int | None = None

    @field_validator("name")
    @classmethod
    def normalize_name(cls, value: str | None) -> str | None:
        if value is not None:
            val = value.strip()
            if not val:
                raise ValueError("Exercise name cannot be blank.")
            return val
        return value


class ExerciseOut(BaseModel):
    """Public representation of a logged exercise."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    date: date
    name: str
    category: str = "other"
    exercise_catalog_id: int | None = None
    workout_session_id: int | None = None
    sets: int | None = None
    reps: int | None = None
    weight_kg: float | None = None
    duration_minutes: int | None = None
    distance_km: float | None = None
    intensity: str | None = None
    effort_rating: int | None = None
    calories_burned: float
    is_pr: bool = False


class WorkoutSessionCreate(BaseModel):
    """Input for starting a new workout session."""

    date: Date | None = None
    notes: str | None = Field(default=None, max_length=500)


class WorkoutSessionUpdate(BaseModel):
    """Input for updating a workout session status or notes."""

    status: Literal["active", "completed", "abandoned"] | None = None
    notes: str | None = Field(default=None, max_length=500)


def _as_utc(value: datetime) -> datetime:
    return value.replace(tzinfo=timezone.utc) if value.tzinfo is None else value


# SQLite drops the time zone. Without it, apps read the time as local.
UtcDatetime = Annotated[datetime, AfterValidator(_as_utc)]


class WorkoutSessionOut(BaseModel):
    """Public representation of a workout session."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    user_id: int
    date: date
    started_at: UtcDatetime | None = None
    completed_at: UtcDatetime | None = None
    status: str
    notes: str | None = None


class ExerciseHistoryOut(BaseModel):
    """History and personal best summary for an exercise."""

    last: ExerciseOut | None = None
    best_weight_kg: float | None = None
    best_est_1rm: float | None = None
    times_logged: int = 0


class ExerciseProgressOut(BaseModel):
    """The best set of an exercise on one day."""

    date: date
    best_weight_kg: float
    best_est_1rm: float


# ============================================================
# TRAINING ADEQUACY
# ============================================================


class MuscleGroupStatus(BaseModel):
    """Training status for a single muscle group."""

    muscle_group: str
    status: str  # "undertrained" | "adequate" | "high"
    sets_completed: float
    target_min: float
    target_max: float


class CardioWeekOut(BaseModel):
    minutes: float = 0.0
    target_minutes: int = 90
    status: str = "low"


class CardioStatusOut(BaseModel):
    total_duration_minutes: float = 0.0
    effective_duration_minutes: float = 0.0
    target_minutes: float = 30.0
    min_minutes: float = 15.0
    has_meaningful_cardio: bool = False
    completion_ratio: float = 0.0
    duration_status: str = "none"  # "complete" | "incomplete" | "unknown" | "none"
    has_missing_duration: bool = False
    total_distance_km: float = 0.0


class TrainingAdequacyResponse(BaseModel):
    """
    Structured training adequacy evaluation.

    Answers: given the user's recent work, goal, experience, and
    frequency, what areas are well-trained and what areas need
    attention?
    """

    # Overall workout status for the current period
    overall_status: str  # "insufficient" | "adequate" | "high"

    # Recommended action for the current session
    # "continue_workout" | "workout_adequate" | "prioritize_next_session" | "rest"
    session_action: str

    # Per-muscle-group breakdown
    muscle_groups: list[MuscleGroupStatus] = Field(default_factory=list)

    # What to do next — specific exercise suggestions or textual guidance
    recommended_next: list[str] = Field(default_factory=list)

    # Human-readable explanation
    summary: str
    detail: str

    # How many exercises have been logged in the current session/day
    exercises_today: int = 0

    # Total sets logged today across all muscle groups
    total_sets_today: float = 0

    cardio_week: CardioWeekOut = Field(default_factory=CardioWeekOut)
    cardio_status: CardioStatusOut | None = None


# ============================================================
# DAILY SUMMARY
# ============================================================


class DailySummaryOut(BaseModel):
    """Calculated calorie summary for a particular date."""

    model_config = ConfigDict(from_attributes=True)

    date: date
    calories_in: int
    calories_out: int
    net_calories: int


class DailyProgressOut(DailySummaryOut):
    """A day's summary alongside the user's current daily targets."""

    # None until the user's weight is known, since targets depend on it.
    calorie_target: int | None = None
    protein_target: int | None = None


# ============================================================
# USER GOAL
# ============================================================


class UserGoalUpdate(BaseModel):
    """Input for creating or updating the user's fitness goal."""

    goal_type: str | None = Field(default=None, max_length=50)
    target_weight: float | None = Field(default=None, gt=0)
    target_date: date | None = None
    activity_level: str | None = Field(default=None, max_length=50)
    training_days_per_week: int | None = Field(default=None, ge=1, le=7)
    training_experience: str | None = Field(default=None, max_length=50)
    available_equipment: str | None = Field(default=None, max_length=200)
    dietary_preference: str | None = Field(default=None, max_length=50)
    foods_to_avoid: str | None = Field(default=None, max_length=300)


class UserGoalOut(BaseModel):
    """Public representation of the user's current fitness goal."""

    model_config = ConfigDict(from_attributes=True)

    id: int | None = None
    goal_type: str | None = None
    target_weight: float | None = None
    target_date: date | None = None
    activity_level: str | None = None
    training_days_per_week: int | None = None
    training_experience: str | None = None
    available_equipment: str | None = None
    dietary_preference: str | None = None
    foods_to_avoid: str | None = None


# ============================================================
# RECOMMENDATIONS
# ============================================================


class RecommendationItem(BaseModel):
    """A single food or exercise item within a recommendation."""

    name: str
    calories: float | None = None
    protein: float | None = None
    carbs: float | None = None
    fat: float | None = None
    # Food-specific
    food_id: int | None = None
    portion_id: int | None = None
    quantity: float | None = None
    unit: str | None = None
    gram_weight: float | None = None
    # Exercise-specific
    exercise_catalog_id: int | None = None
    category: str | None = None
    sets: int | None = None
    reps: int | None = None
    weight_kg: float | None = None
    rest_seconds: int | None = None
    last_performance: str | None = None
    duration_minutes: int | None = None
    description: str | None = None


class RecommendationResponse(BaseModel):
    """Response from the recommendation endpoint."""

    has_recommendation: bool
    type: str | None = None          # "meal" | "exercise" | "none"
    title: str | None = None
    reason: str
    meal_type: str | None = None     # "breakfast" | "lunch" | "dinner" | "snack"
    items: list[RecommendationItem] = Field(default_factory=list)




class RecipeCreate(BaseModel):
    name: str = Field(min_length=1, max_length=255)
    servings: float = Field(gt=0, le=200)
    cooked_weight_g: float | None = Field(default=None, gt=0)
    ingredients: list[MealItemCreate] = Field(min_length=1, max_length=60)

    @field_validator("name")
    @classmethod
    def _strip_name(cls, value: str) -> str:
        val = value.strip()
        if not val:
            raise ValueError("Recipe name cannot be blank.")
        return val


class RecipeIngredientOut(BaseModel):
    id: int | None = None
    food_id: int
    food_name: str
    portion_id: int | None = None
    portion_name: str | None = None
    quantity: float
    unit: str
    gram_weight: float
    calories: float
    protein: float
    carbs: float
    fat: float


class RecipeOut(BaseModel):
    id: int
    food_id: int
    name: str
    servings: float
    cooked_weight_g: float | None = None
    total_grams: float
    cooked_grams: float
    portion_grams: float
    total_calories: float
    total_protein: float
    total_carbs: float
    total_fat: float
    calories_per_portion: float
    protein_per_portion: float
    carbs_per_portion: float
    fat_per_portion: float
    calories_per_100g: float
    protein_per_100g: float
    carbs_per_100g: float
    fat_per_100g: float
    portions: list[FoodPortionOut] = Field(default_factory=list)
    ingredients: list[RecipeIngredientOut] = Field(default_factory=list)



class MealCopyRequest(BaseModel):
    date: date
    meal_type: str | None = None

    @field_validator("meal_type")
    @classmethod
    def _validate_meal_type(cls, value: str | None) -> str | None:
        if value is None:
            return None
        val = value.strip().lower()
        if val not in ("breakfast", "lunch", "dinner", "snack"):
            return "snack"
        return val
