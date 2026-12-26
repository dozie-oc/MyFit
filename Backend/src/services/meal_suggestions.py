"""
Builds a meal from the foods a user may eat.

Foods are sorted into roles (grain, fruit, protein, ...) by name and
nutrition. Each day takes the next food in every role, so suggestions rotate
but stay the same however often they are refreshed on one day. Portions are
sized to the calories available for the meal.
"""

import math
import zlib
from collections.abc import Callable, Collection, Mapping
from dataclasses import dataclass
from datetime import date as Date

from src.models import FoodItem, FoodPortion
from src.services.food_access import EGGS, FISH, MEAT, SHELLFISH, _word_in_text

# Share of the day's calories each meal gets, in the order they are eaten.
MEAL_SHARES = {"breakfast": 0.25, "lunch": 0.30, "dinner": 0.30, "snack": 0.15}
MAX_SNACK_CALORIES = 400.0


@dataclass(frozen=True)
class SuggestedFood:
    food: FoodItem
    grams: float
    description: str

    @property
    def calories(self) -> float:
        return self.food.calories_per_100g * self.grams / 100


@dataclass(frozen=True)
class _Role:
    words: Collection[str]
    # Rules out look-alikes such as oat milk, fish oil and egg noodles.
    fits: Callable[[FoodItem], bool]
    min_grams: float = 0
    max_grams: float = 0


_ROLES = {
    "grain": _Role(
        {"oat", "oatmeal", "porridge", "cereal", "granola", "muesli", "bread",
         "toast", "bagel", "pancake"},
        lambda f: f.carbs_per_100g >= 10, 40, 300,
    ),
    "fruit": _Role(
        {"fruit", "banana", "apple", "berry", "blueberry", "strawberry",
         "raspberry", "orange", "mango", "pineapple", "grape", "pear", "peach",
         "kiwi", "papaya", "watermelon", "melon"},
        lambda f: 20 <= f.calories_per_100g <= 120 and f.protein_per_100g < 3,
    ),
    "yogurt": _Role(
        {"yogurt", "yoghurt", "skyr", "cottage cheese"},
        lambda f: f.protein_per_100g >= 3, 100, 250,
    ),
    "egg": _Role(EGGS - {"mayonnaise", "mayo", "meringue"},
                 lambda f: f.protein_per_100g >= 8 and f.carbs_per_100g <= 5),
    "carb": _Role(
        {"rice", "quinoa", "potato", "yam", "plantain", "pasta", "spaghetti",
         "noodle", "couscous", "bulgur", "bread", "tortilla"},
        lambda f: f.carbs_per_100g >= 10, 75, 350,
    ),
    "protein": _Role(
        (MEAT | FISH | SHELLFISH | {"tofu", "tempeh", "seitan", "bean", "lentil", "chickpea"})
        - {"bacon", "gelatin", "caviar"},
        lambda f: f.protein_per_100g >= 7 and "cheese" not in f.name.lower(), 80, 250,
    ),
}


def meal_budget(meal_type: str, calories_left: float) -> float:
    """Calories for this meal, leaving room for the ones after it."""
    meals = list(MEAL_SHARES)
    to_come = meals[meals.index(meal_type):]
    budget = calories_left * MEAL_SHARES[meal_type] / sum(MEAL_SHARES[m] for m in to_come)
    return min(budget, MAX_SNACK_CALORIES) if meal_type == "snack" else budget


def suggest_meal(
    *,
    meal_type: str,
    foods: Collection[FoodItem],
    dishes: Collection[FoodItem],
    portions: Mapping[int, FoodPortion],
    calories_left: float,
    today: Date,
    user_id: int,
    eaten_today: Collection[int] = (),
) -> list[SuggestedFood]:
    """
    Suggest a meal, or [] if there are no foods to build one from.

    `foods` are combined by role. `dishes` are the user's own meals that stand
    alone, offered every other day. `portions` maps a food id to its everyday
    portion, where it has one.
    """
    budget = meal_budget(meal_type, calories_left)
    turn = today.toordinal() + list(MEAL_SHARES).index(meal_type)
    period = 1

    def pick(options: Collection[FoodItem]) -> FoodItem | None:
        """The next food in turn, going through every combination of picks."""
        nonlocal period
        options = [f for f in options if f.id not in eaten_today] or list(options)
        if not options:
            return None
        options.sort(key=lambda f: zlib.crc32(f"{user_id}:{f.id}".encode()))
        count = len(options)
        # Without the extra step, lists of similar length would move in lockstep.
        step = turn // math.lcm(period, count) % math.gcd(period, count)
        period *= count
        return options[(turn + step) % count]

    def role(*names: str) -> FoodItem | None:
        return pick([f for f in foods if any(_has_role(f, n) for n in names)])

    if dishes:
        turn, is_foods_turn = divmod(turn, 2)
        if not is_foods_turn:
            dish = pick(dishes)
            return _fit([_serve_dish(dish, portions.get(dish.id), budget)], calories_left)

    # (role, share of the calories left once countable foods are taken out)
    if meal_type == "breakfast":
        shared = [("grain", role("grain"), 0.65)]
        extras = [role("fruit")]
        side, eggs = role("yogurt", "egg"), 2
    elif meal_type == "snack":
        shared, extras = [], [role("fruit")]
        side, eggs = role("yogurt", "egg"), 2
    else:
        shared = [
            # Protein first: the last foods are dropped when calories run short.
            ("protein", role("protein") or role("egg"), 0.5),
            ("carb", role("carb") or role("grain"), 0.5),
        ]
        extras = []
        side, eggs = (role("yogurt", "egg") if budget >= 500 else None), 1

    if side is not None and _has_role(side, "yogurt"):
        shared.append(("yogurt", side, 0.35 if meal_type == "breakfast" else 0.2))
    elif side is not None:
        extras.append(side)

    counted = [
        _serve_countable(f, portions.get(f.id), eggs if _has_role(f, "egg") else 1)
        for f in extras if f is not None
    ]
    shared = [(name, f, share) for name, f, share in shared if f is not None]
    to_share = max(0.0, budget - sum(c.calories for c in counted))
    total_share = sum(share for _, _, share in shared)

    suggested: dict[int, SuggestedFood] = {}
    for name, food, share in shared:
        limits = _ROLES[name]
        grams = to_share * share / total_share / max(food.calories_per_100g, 1) * 100
        grams = _round_down(min(limits.max_grams, max(limits.min_grams, grams)))
        suggested.setdefault(food.id, SuggestedFood(food, grams, f"{grams:g}g"))
    for item in counted:
        suggested.setdefault(item.food.id, item)

    return _fit(list(suggested.values()) or _most_protein(foods, budget), calories_left)


def _has_role(food: FoodItem, name: str) -> bool:
    role = _ROLES[name]
    lower = food.name.lower()
    return role.fits(food) and any(_word_in_text(w, lower) for w in role.words)


def has_any_role(food: FoodItem) -> bool:
    return any(_has_role(food, name) for name in _ROLES)


def _round_down(grams: float) -> float:
    return max(10.0, grams // 10 * 10)


def _serve_countable(
    food: FoodItem, portion: FoodPortion | None, count: int
) -> SuggestedFood:
    """Fruit and eggs: whole ones rather than an odd number of grams."""
    if portion is None or not 30 <= portion.gram_weight <= 300:
        grams = 50.0 * count if _has_role(food, "egg") else 120.0
        return SuggestedFood(food, grams, f"{grams:g}g")
    return _serve_portions(food, portion, count if portion.gram_weight < 80 else 1)


def _serve_portions(food: FoodItem, portion: FoodPortion, count: float) -> SuggestedFood:
    grams = round(portion.gram_weight * count, 1)
    name = portion.name if count == 1 else f"{count:g} × {portion.name}"
    return SuggestedFood(food, grams, f"{name} ({grams:g}g)")


def _serve_dish(
    dish: FoodItem, portion: FoodPortion | None, budget: float
) -> SuggestedFood:
    per_100g = max(dish.calories_per_100g, 1)
    if portion is None:
        grams = _round_down(min(500.0, max(100.0, budget / per_100g * 100)))
        return SuggestedFood(dish, grams, f"{grams:g}g")
    portion_calories = per_100g * portion.gram_weight / 100
    halves = round(budget / portion_calories * 2)
    return _serve_portions(dish, portion, min(3.0, max(0.5, halves / 2)))


def _most_protein(foods: Collection[FoodItem], budget: float) -> list[SuggestedFood]:
    """Fallback when nothing fits a role: the foods richest in protein."""
    ranked = sorted(
        (f for f in foods if f.calories_per_100g > 0),
        key=lambda f: f.protein_per_100g / f.calories_per_100g,
        reverse=True,
    )[:3]
    result = []
    for food in ranked:
        grams = budget / len(ranked) / food.calories_per_100g * 100
        grams = _round_down(min(150.0, max(50.0, grams)))
        result.append(SuggestedFood(food, grams, f"{grams:g}g"))
    return result


def _fit(items: list[SuggestedFood], calories_left: float) -> list[SuggestedFood]:
    """Never go over the calories left: drop extras, then shrink the last food."""
    while len(items) > 1 and sum(i.calories for i in items) > calories_left:
        items.pop()
    if items and items[0].calories > calories_left:
        food = items[0].food
        grams = _round_down(calories_left / food.calories_per_100g * 100)
        items = [SuggestedFood(food, grams, f"{grams:g}g")]
    return items
