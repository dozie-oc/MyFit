import re
from collections.abc import Iterable
from sqlalchemy import and_, or_

from src.models import FoodItem, FoodPortion

# Single source for both the diet setting and the "foods to avoid" list.
FISH = {
    "fish", "salmon", "tuna", "cod", "tilapia", "trout", "sardine", "mackerel",
    "anchovy", "haddock", "halibut", "herring", "pollock", "snapper", "catfish",
    "swordfish", "sea bass", "caviar", "surimi",
}
SHELLFISH = {
    "shellfish", "seafood", "shrimp", "prawn", "crab", "lobster", "crayfish",
    "oyster", "mussel", "clam", "scallop", "squid", "calamari", "octopus",
}
MEAT = {
    "meat", "chicken", "beef", "pork", "turkey", "bacon", "steak", "lamb", "duck",
    "sausage", "ham", "veal", "goat", "mutton", "venison", "salami", "pepperoni",
    "chorizo", "prosciutto", "frankfurter", "hot dog", "hamburger", "cheeseburger",
    "meatball", "meatloaf", "liver", "gelatin",
}
DAIRY = {
    "milk", "cheese", "yogurt", "yoghurt", "butter", "cream", "whey", "kefir",
    "casein", "buttermilk", "custard", "ghee", "cheeseburger", "cheesecake",
    "mozzarella", "cheddar", "parmesan", "ricotta", "feta",
}
EGGS = {"egg", "omelet", "omelette", "mayonnaise", "mayo", "meringue", "frittata", "quiche"}
GLUTEN = {
    "wheat", "bread", "pasta", "oat", "oatmeal", "barley", "rye", "couscous", "cereal",
    "noodle", "flour", "spaghetti", "macaroni", "semolina", "bulgur", "seitan",
    "cracker", "bagel", "tortilla", "granola", "biscuit", "cake", "cookie", "pizza",
}
NUTS = {"peanut", "almond", "cashew", "walnut", "pecan", "hazelnut", "pistachio", "macadamia"}

AVOID_ALIASES = {
    "dairy": DAIRY, "lactose": DAIRY, "gluten": GLUTEN, "egg": EGGS, "nut": NUTS,
    "fish": FISH, "shellfish": SHELLFISH, "seafood": FISH | SHELLFISH, "meat": MEAT,
    "soy": {"tofu", "tempeh", "edamame", "miso"},
}


def _word_in_text(word: str, text: str) -> bool:
    """
    True if `word`, singular or plural, appears as a whole word in `text`.
    'egg' matches 'eggs' but not 'eggplant'; 'anchovy' matches 'anchovies'.
    """
    stem = re.escape(word)
    if len(word) > 2 and word.endswith("y") and word[-2] not in "aeiou":
        stem = f"(?:{stem}|{re.escape(word[:-1])}ies)"
    return bool(re.search(rf"(?<!\w){stem}(?:s|es)?(?!\w)", text))


def _singular(term: str) -> str:
    if len(term) > 4 and term.endswith("ies"):
        return term[:-3] + "y"
    if len(term) > 3 and term.endswith("s") and not term.endswith(("ss", "us", "is")):
        return term[:-1]
    return term


def parse_avoid_terms(text: str | None) -> list[str]:
    if not text:
        return []
    parts = re.split(r"[,;\n]+| and ", text.lower())
    return [p.strip() for p in parts if p and p.strip()]


def matches_avoid(food_name: str, terms: Iterable[str]) -> bool:
    lower_name = food_name.lower()
    for raw in terms:
        for term in parse_avoid_terms(raw):
            singular = _singular(term)
            words = {term, singular} | AVOID_ALIASES.get(singular, set())
            if any(_word_in_text(w, lower_name) for w in words):
                return True
    return False


def visible_food(user_id: int, include_hidden: bool = False) -> list:
    """WHERE conditions for foods a user may see: shared catalog + their own."""
    conds = [
        FoodItem.deleted_at.is_(None),
        or_(FoodItem.user_id.is_(None), FoodItem.user_id == user_id),
    ]
    if not include_hidden:
        conds.append(FoodItem.kind != "quick")
    return conds


def visible_portion(user_id: int):
    return and_(
        FoodPortion.deleted_at.is_(None),
        or_(FoodPortion.user_id.is_(None), FoodPortion.user_id == user_id),
    )


