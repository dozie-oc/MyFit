from datetime import date, timedelta

import httpx
import pytest
from fastapi.testclient import TestClient
from sqlmodel import Session, SQLModel

from src.database import get_session
from src.main import app
from src.models import FoodItem, FoodPortion
from tests.conftest import make_test_engine

engine = make_test_engine()


def get_test_session():
    with Session(engine) as session:
        yield session


@pytest.fixture(autouse=True)
def clean_db():
    SQLModel.metadata.create_all(engine)
    yield
    SQLModel.metadata.drop_all(engine)


@pytest.fixture
def client():
    app.dependency_overrides[get_session] = get_test_session
    with TestClient(app) as test_client:
        yield test_client
    app.dependency_overrides.clear()


def _headers(client, username):
    res = client.post(
        "/auth/register",
        json={
            "username": username,
            "password": "StrongPassword123!",
            "weight": 70.0,
            "height": 175.0,
            "birthdate": "1995-05-15",
        },
    )
    assert res.status_code == 201
    res = client.post(
        "/auth/login",
        json={"username": username, "password": "StrongPassword123!"},
    )
    assert res.status_code == 200
    return {"Authorization": f"Bearer {res.json()['access_token']}"}


@pytest.fixture
def user_a(client):
    return _headers(client, "cook_a")


@pytest.fixture
def user_b(client):
    return _headers(client, "cook_b")


def _user_id(client, headers):
    return client.get("/auth/me", headers=headers).json()["id"]


def _add_food(**kwargs):
    defaults = dict(
        calories_per_100g=100.0,
        protein_per_100g=5.0,
        carbs_per_100g=10.0,
        fat_per_100g=2.0,
    )
    defaults.update(kwargs)
    with Session(engine) as session:
        food = FoodItem(**defaults)
        session.add(food)
        session.commit()
        session.refresh(food)
        return food.id


def _add_portion(**kwargs):
    with Session(engine) as session:
        portion = FoodPortion(**kwargs)
        session.add(portion)
        session.commit()
        session.refresh(portion)
        return portion.id


def _meal(client, headers, item, date="2026-10-20"):
    return client.post(
        "/meals",
        json={"date": date, "meal_type": "lunch", "items": [item]},
        headers=headers,
    )


def _food_ids(res):
    assert res.status_code == 200
    return {f["id"] for f in res.json()}


# ── Q1: visibility scoping ───────────────────────────


def test_other_users_custom_food_is_hidden(client, user_a, user_b):
    a_id = _user_id(client, user_a)
    food_id = _add_food(name="Secret Stew", kind="custom", user_id=a_id)

    assert food_id in _food_ids(client.get("/foods", headers=user_a))
    assert food_id not in _food_ids(client.get("/foods", headers=user_b))
    assert food_id not in _food_ids(
        client.get("/foods/search", params={"q": "Secret"}, headers=user_b)
    )
    assert client.get(f"/foods/{food_id}", headers=user_b).status_code == 404
    assert client.get(f"/foods/{food_id}", headers=user_a).status_code == 200

    res = _meal(client, user_b, {"food_id": food_id, "quantity": 100, "unit": "g"})
    assert res.status_code == 400
    res = _meal(client, user_a, {"food_id": food_id, "quantity": 100, "unit": "g"})
    assert res.status_code == 201
    assert res.json()["items"][0]["food_kind"] == "custom"


def test_food_out_has_kind(client, user_a):
    food_id = _add_food(name="Plain Rice")
    res = client.get(f"/foods/{food_id}", headers=user_a)
    assert res.json()["kind"] == "catalog"


def test_personal_portion_is_private(client, user_a, user_b):
    a_id = _user_id(client, user_a)
    food_id = _add_food(name="Rice")
    portion_id = _add_portion(
        food_id=food_id, user_id=a_id, name="my plate",
        quantity=1, unit="portion", gram_weight=250,
    )

    a_portions = client.get(f"/foods/{food_id}", headers=user_a).json()["portions"]
    b_portions = client.get(f"/foods/{food_id}", headers=user_b).json()["portions"]
    assert portion_id in {p["id"] for p in a_portions}
    assert portion_id not in {p["id"] for p in b_portions}

    item = {"food_id": food_id, "quantity": 1, "portion_id": portion_id}
    assert _meal(client, user_b, item).status_code == 400
    res = _meal(client, user_a, item)
    assert res.status_code == 201
    assert res.json()["items"][0]["gram_weight"] == 250


def test_portion_of_another_food_rejected(client, user_a):
    food_id = _add_food(name="Rice")
    other_id = _add_food(name="Beans")
    portion_id = _add_portion(
        food_id=other_id, name="1 cup", quantity=1, unit="cup", gram_weight=170,
    )
    item = {"food_id": food_id, "quantity": 1, "portion_id": portion_id}
    assert _meal(client, user_a, item).status_code == 400


def test_quick_food_hidden_from_lists(client, user_a):
    a_id = _user_id(client, user_a)
    food_id = _add_food(name="Lunch estimate", kind="quick", user_id=a_id)
    assert food_id not in _food_ids(client.get("/foods", headers=user_a))
    assert food_id not in _food_ids(
        client.get("/foods/search", params={"q": "Lunch"}, headers=user_a)
    )


def test_recommendations_use_own_foods_but_never_other_users(client, user_a, user_b):
    _add_food(name="Zzcustom Pie", kind="custom", user_id=_user_id(client, user_a),
              calories_per_100g=200, protein_per_100g=20)

    def suggested(headers):
        res = client.get(
            "/recommendations/today", params={"type": "meal"}, headers=headers
        )
        assert res.status_code == 200
        return [i["name"] for i in res.json()["items"]]

    assert suggested(user_a) == ["Zzcustom Pie"]
    assert suggested(user_b) == []


# ── Q2: custom food endpoints ────────────────────────


def test_create_custom_food_serving_basis(client, user_a):
    res = client.post(
        "/foods/custom",
        json={
            "name": "  Jollof Rice  ",
            "basis": "serving",
            "serving_grams": 150,
            "serving_name": "plate",
            "calories": 300,
            "protein": 6,
            "carbs": 45,
            "fat": 9,
        },
        headers=user_a,
    )
    assert res.status_code == 201
    body = res.json()
    assert body["name"] == "Jollof Rice"
    assert body["kind"] == "custom"
    assert pytest.approx(body["calories_per_100g"], rel=1e-3) == 200.0
    assert pytest.approx(body["protein_per_100g"], rel=1e-3) == 4.0
    assert pytest.approx(body["carbs_per_100g"], rel=1e-3) == 30.0
    assert pytest.approx(body["fat_per_100g"], rel=1e-3) == 6.0
    assert len(body["portions"]) == 1
    assert body["portions"][0]["name"] == "1 plate"
    assert body["portions"][0]["gram_weight"] == 150.0


def test_create_custom_food_per_100g_basis(client, user_a):
    res = client.post(
        "/foods/custom",
        json={
            "name": "Garri",
            "basis": "per_100g",
            "calories": 350,
            "protein": 2,
            "carbs": 84,
            "fat": 1,
        },
        headers=user_a,
    )
    assert res.status_code == 201
    body = res.json()
    assert body["calories_per_100g"] == 350.0
    assert body["carbs_per_100g"] == 84.0
    assert body["portions"] == []


def test_custom_food_density_validation(client, user_a):
    res_cal = client.post(
        "/foods/custom",
        json={"name": "Too Dense", "basis": "per_100g", "calories": 950},
        headers=user_a,
    )
    assert res_cal.status_code == 422

    res_mac = client.post(
        "/foods/custom",
        json={
            "name": "Impossible Macros",
            "basis": "per_100g",
            "calories": 400,
            "protein": 50,
            "carbs": 40,
            "fat": 20,
        },
        headers=user_a,
    )
    assert res_mac.status_code == 422


def test_custom_food_duplicate_name_per_user(client, user_a, user_b):
    payload = {"name": "My Oats", "basis": "per_100g", "calories": 370}
    assert client.post("/foods/custom", json=payload, headers=user_a).status_code == 201
    assert (
        client.post(
            "/foods/custom",
            json={"name": "my oats", "basis": "per_100g", "calories": 360},
            headers=user_a,
        ).status_code
        == 409
    )
    assert client.post("/foods/custom", json=payload, headers=user_b).status_code == 201


def test_custom_food_update_and_delete_and_logged_meal_survival(client, user_a, user_b):
    created = client.post(
        "/foods/custom",
        json={
            "name": "Plantain",
            "basis": "serving",
            "serving_grams": 100,
            "calories": 120,
            "carbs": 30,
        },
        headers=user_a,
    ).json()
    food_id = created["id"]

    # Other user cannot PATCH or DELETE
    assert (
        client.patch(
            f"/foods/custom/{food_id}",
            json={"calories": 150},
            headers=user_b,
        ).status_code
        == 404
    )
    assert client.delete(f"/foods/custom/{food_id}", headers=user_b).status_code == 404

    # Owner updates serving_grams and calories
    patched = client.patch(
        f"/foods/custom/{food_id}",
        json={"basis": "serving", "serving_grams": 200, "calories": 300},
        headers=user_a,
    )
    assert patched.status_code == 200
    assert pytest.approx(patched.json()["calories_per_100g"], rel=1e-3) == 150.0
    assert patched.json()["portions"][0]["gram_weight"] == 200.0

    # Log a meal before deleting the food
    meal_res = _meal(client, user_a, {"food_id": food_id, "quantity": 100, "unit": "g"})
    assert meal_res.status_code == 201
    meal_id = meal_res.json()["id"]

    # Delete food
    del_res = client.delete(f"/foods/custom/{food_id}", headers=user_a)
    assert del_res.status_code in (200, 204)

    # Disappears from list and search
    assert food_id not in _food_ids(client.get("/foods", headers=user_a))
    assert food_id not in _food_ids(
        client.get("/foods/search", params={"q": "Plantain"}, headers=user_a)
    )

    # Logged meal still displays food name and nutrition
    meals = client.get("/meals", headers=user_a).json()
    logged = next(m for m in meals if m["id"] == meal_id)
    assert logged["items"][0]["food_name"] == "Plantain"
    assert logged["calories"] == 150.0


# ── Q3: personal portions ────────────────────────────


def test_personal_portion_endpoints(client, user_a, user_b):
    food_id = _add_food(name="White Rice", calories_per_100g=130.0)

    # Create personal portion
    res = client.post(
        f"/foods/{food_id}/portions",
        json={"name": "my plate of rice", "grams": 240},
        headers=user_a,
    )
    assert res.status_code == 201
    portion = res.json()
    portion_id = portion["id"]
    assert portion["name"] == "my plate of rice"
    assert portion["gram_weight"] == 240.0
    assert portion["quantity"] == 1.0
    assert portion["unit"] == "portion"

    # Duplicate name for same food and user -> 409
    dup = client.post(
        f"/foods/{food_id}/portions",
        json={"name": "My Plate Of Rice", "grams": 200},
        headers=user_a,
    )
    assert dup.status_code == 409

    # Other user doesn't see it
    b_food = client.get(f"/foods/{food_id}", headers=user_b).json()
    assert portion_id not in {p["id"] for p in b_food["portions"]}

    # Logging 1.5x with it resolves quantity * grams = 360g -> 468 kcal
    meal_a = _meal(
        client,
        user_a,
        {"food_id": food_id, "quantity": 1.5, "portion_id": portion_id},
    )
    assert meal_a.status_code == 201
    assert meal_a.json()["items"][0]["gram_weight"] == 360.0
    assert pytest.approx(meal_a.json()["calories"], rel=1e-3) == 468.0

    # Another user logging with its id gets 400
    meal_b = _meal(
        client,
        user_b,
        {"food_id": food_id, "quantity": 1, "portion_id": portion_id},
    )
    assert meal_b.status_code == 400

    # Delete ownership: user_b gets 404, user_a deletes it
    assert client.delete(f"/foods/portions/{portion_id}", headers=user_b).status_code == 404
    del_res = client.delete(f"/foods/portions/{portion_id}", headers=user_a)
    assert del_res.status_code in (200, 204)
    a_food = client.get(f"/foods/{food_id}", headers=user_a).json()
    assert portion_id not in {p["id"] for p in a_food["portions"]}


# ── Q4: quick add ────────────────────────────────────


def test_quick_add_meal(client, user_a, user_b):
    res = client.post(
        "/meals/quick",
        json={
            "date": "2026-10-20",
            "meal_type": "lunch",
            "name": "Mama Put Lunch",
            "calories": 700,
            "protein": 30,
            "carbs": 80,
            "fat": 25,
        },
        headers=user_a,
    )
    assert res.status_code == 201
    meal = res.json()
    assert meal["calories"] == 700.0
    assert meal["protein"] == 30.0
    assert meal["carbs"] == 80.0
    assert meal["fat"] == 25.0
    assert len(meal["items"]) == 1
    item = meal["items"][0]
    assert item["food_name"] == "Mama Put Lunch"
    assert item["food_kind"] == "quick"
    quick_food_id = item["food_id"]

    # Absent from /foods and /foods/search
    assert quick_food_id not in _food_ids(client.get("/foods", headers=user_a))
    assert quick_food_id not in _food_ids(
        client.get("/foods/search", params={"q": "Mama"}, headers=user_a)
    )

    # Another user can't see or log it
    assert client.get(f"/foods/{quick_food_id}", headers=user_b).status_code == 404
    assert (
        _meal(client, user_b, {"food_id": quick_food_id, "quantity": 100, "unit": "g"}).status_code
        == 400
    )



# ---------------------------------------------------------------------------
# Q8: Recipes
# ---------------------------------------------------------------------------


def test_recipe_endpoints_and_math(client: TestClient, user_a, user_b):
    food_a_id = _add_food(name="Ing A", calories_per_100g=100, protein_per_100g=10, carbs_per_100g=10, fat_per_100g=2)
    food_b_id = _add_food(name="Ing B", calories_per_100g=200, protein_per_100g=20, carbs_per_100g=20, fat_per_100g=4)
    private_b_id = _add_food(name="Secret B", user_id=_user_id(client, user_b), kind="custom")

    # A (100 kcal/100g x 300g = 300 kcal) + B (200 kcal/100g x 100g = 200 kcal) = 500 kcal over 400g
    res = client.post(
        "/recipes",
        json={
            "name": "Jollof Pot",
            "servings": 4,
            "ingredients": [
                {"food_id": food_a_id, "quantity": 300, "unit": "g"},
                {"food_id": food_b_id, "quantity": 100, "unit": "g"},
            ],
        },
        headers=user_a,
    )
    assert res.status_code == 201
    recipe = res.json()
    recipe_food_id = recipe["food_id"]
    assert recipe["total_grams"] == 400.0
    assert recipe["total_calories"] == 500.0
    assert recipe["portion_grams"] == 100.0
    assert recipe["calories_per_portion"] == 125.0
    assert recipe["calories_per_100g"] == 125.0
    portion_id = recipe["portions"][0]["id"]
    assert recipe["portions"][0]["name"] == "1 portion"
    assert recipe["portions"][0]["gram_weight"] == 100.0

    # Logging 1.5 portions -> 187.5 kcal
    meal_res = _meal(client, user_a, {"food_id": recipe_food_id, "portion_id": portion_id, "quantity": 1.5})
    assert meal_res.status_code == 201
    meal_id = meal_res.json()["id"]
    assert meal_res.json()["calories"] == 187.5
    assert meal_res.json()["items"][0]["food_kind"] == "recipe"

    # cooked_weight_g=500 -> per-100g 100 kcal, portion 125g (still 125 kcal/portion)
    upd = client.put(
        f"/recipes/{recipe_food_id}",
        json={
            "name": "Jollof Pot",
            "servings": 4,
            "cooked_weight_g": 500,
            "ingredients": [
                {"food_id": food_a_id, "quantity": 300, "unit": "g"},
                {"food_id": food_b_id, "quantity": 100, "unit": "g"},
            ],
        },
        headers=user_a,
    )
    assert upd.status_code == 200
    u_data = upd.json()
    assert u_data["calories_per_100g"] == 100.0
    assert u_data["portion_grams"] == 125.0
    assert u_data["calories_per_portion"] == 125.0
    assert u_data["portions"][0]["id"] == portion_id

    # Editing recipe doesn't alter earlier logged meal
    meals = client.get("/meals", headers=user_a).json()
    logged = next(m for m in meals if m["id"] == meal_id)
    assert logged["calories"] == 187.5

    # Nested recipe -> 400
    nested = client.post(
        "/recipes",
        json={
            "name": "Meta Soup",
            "servings": 2,
            "ingredients": [{"food_id": recipe_food_id, "quantity": 100, "unit": "g"}],
        },
        headers=user_a,
    )
    assert nested.status_code == 400
    assert "Recipes can't contain other recipes yet" in nested.json()["detail"]

    # Another user's custom food as ingredient -> 400
    stolen = client.post(
        "/recipes",
        json={
            "name": "Stolen Stew",
            "servings": 2,
            "ingredients": [{"food_id": private_b_id, "quantity": 100, "unit": "g"}],
        },
        headers=user_a,
    )
    assert stolen.status_code == 400

    # Too-low cooked weight (500 kcal / 40g -> 1250 kcal/100g) -> 422
    too_low = client.post(
        "/recipes",
        json={
            "name": "Ultra Dense",
            "servings": 2,
            "cooked_weight_g": 40,
            "ingredients": [
                {"food_id": food_a_id, "quantity": 300, "unit": "g"},
                {"food_id": food_b_id, "quantity": 100, "unit": "g"},
            ],
        },
        headers=user_a,
    )
    assert too_low.status_code == 422

    # Another user's GET or PUT -> 404
    assert client.get(f"/recipes/{recipe_food_id}", headers=user_b).status_code == 404
    assert (
        client.put(
            f"/recipes/{recipe_food_id}",
            json={
                "name": "Hijack",
                "servings": 2,
                "ingredients": [{"food_id": food_a_id, "quantity": 100, "unit": "g"}],
            },
            headers=user_b,
        ).status_code
        == 404
    )

    # DELETE via /foods/custom/{id} works
    assert client.delete(f"/foods/custom/{recipe_food_id}", headers=user_a).status_code == 204
    assert client.get(f"/recipes/{recipe_food_id}", headers=user_a).status_code == 404



# ---------------------------------------------------------------------------
# Q10: Copy a logged meal
# ---------------------------------------------------------------------------


def test_copy_meal(client: TestClient, user_a, user_b):
    # Create a custom food and log it in a meal
    cf = client.post(
        "/foods/custom",
        json={
            "name": "Morning Oats",
            "serving_name": "1 bowl",
            "serving_grams": 200,
            "calories": 350,
            "protein": 12,
            "carbs": 55,
            "fat": 7,
        },
        headers=user_a,
    ).json()
    food_id = cf["id"]
    portion_id = cf["portions"][0]["id"]

    orig = client.post(
        "/meals",
        json={
            "date": "2026-10-20",
            "meal_type": "breakfast",
            "items": [{"food_id": food_id, "portion_id": portion_id, "quantity": 1}],
        },
        headers=user_a,
    ).json()
    meal_id = orig["id"]
    assert orig["calories"] == 350.0

    # Delete the custom food before copying
    assert client.delete(f"/foods/custom/{food_id}", headers=user_a).status_code == 204

    # Another user gets 404 trying to copy user_a's meal
    assert (
        client.post(
            f"/meals/{meal_id}/copy",
            json={"date": "2026-10-21"},
            headers=user_b,
        ).status_code
        == 404
    )

    # Copy meal to a new date; totals equal original even though the food was deleted
    copy_res = client.post(
        f"/meals/{meal_id}/copy",
        json={"date": "2026-10-21", "meal_type": "lunch"},
        headers=user_a,
    )
    assert copy_res.status_code == 201
    copied = copy_res.json()
    assert copied["id"] != meal_id
    assert copied["date"] == "2026-10-21"
    assert copied["meal_type"] == "lunch"
    assert copied["calories"] == 350.0
    assert copied["protein"] == 12.0
    assert copied["carbs"] == 55.0
    assert copied["fat"] == 7.0
    assert len(copied["items"]) == 1
    assert copied["items"][0]["food_name"] == "Morning Oats"
    assert copied["items"][0]["calories"] == 350.0

    # Daily summary on target date was recalculated
    summary = client.get("/summary/2026-10-21", headers=user_a).json()
    assert summary["calories_in"] == 350.0


# ── Deleted foods and portions stay usable where already logged ───────


def test_meal_with_deleted_food_can_be_edited_but_not_logged_again(client, user_a):
    uid = _user_id(client, user_a)
    stew = _add_food(name="Stew", user_id=uid, kind="custom")
    rice = _add_food(name="Rice")
    meal_id = _meal(client, user_a, {"food_id": stew, "quantity": 100, "unit": "g"}).json()["id"]
    other_id = _meal(client, user_a, {"food_id": rice, "quantity": 100, "unit": "g"}).json()["id"]
    assert client.delete(f"/foods/custom/{stew}", headers=user_a).status_code == 204

    items = [
        {"food_id": stew, "quantity": 100, "unit": "g"},
        {"food_id": rice, "quantity": 150, "unit": "g"},
    ]
    res = client.put(f"/meals/{meal_id}", json={"items": items}, headers=user_a)
    assert res.status_code == 200
    assert res.json()["calories"] == 250.0

    # Still gone for new meals and for meals that never contained it
    assert _meal(client, user_a, items[0]).status_code == 400
    res = client.put(f"/meals/{other_id}", json={"items": items}, headers=user_a)
    assert res.status_code == 400


def test_meal_with_deleted_portion_keeps_its_weight(client, user_a):
    rice = _add_food(name="Rice")

    def add_portion(name, grams):
        return client.post(
            f"/foods/{rice}/portions", json={"name": name, "grams": grams}, headers=user_a
        )

    bowl = add_portion("bowl", 200).json()["id"]
    item = {"food_id": rice, "portion_id": bowl, "quantity": 1}
    meal_id = _meal(client, user_a, item).json()["id"]
    assert client.delete(f"/foods/portions/{bowl}", headers=user_a).status_code == 204

    # A portion added afterwards must not take over the deleted one's id
    assert add_portion("mug", 300).json()["id"] != bowl
    res = client.put(f"/meals/{meal_id}", json={"items": [item]}, headers=user_a)
    assert res.status_code == 200
    assert res.json()["items"][0]["gram_weight"] == 200.0

    # Hidden everywhere else, and its name is free again
    assert _meal(client, user_a, item).status_code == 400
    portions = client.get(f"/foods/{rice}", headers=user_a).json()["portions"]
    assert bowl not in [p["id"] for p in portions]
    assert client.delete(f"/foods/portions/{bowl}", headers=user_a).status_code == 404
    assert add_portion("bowl", 210).status_code == 201


def test_recipe_with_deleted_ingredient_can_be_edited(client, user_a):
    beans = _add_food(name="Beans", user_id=_user_id(client, user_a), kind="custom")
    body = {
        "name": "Pot",
        "servings": 2,
        "ingredients": [{"food_id": beans, "quantity": 100, "unit": "g"}],
    }
    recipe_id = client.post("/recipes", json=body, headers=user_a).json()["food_id"]
    assert client.delete(f"/foods/custom/{beans}", headers=user_a).status_code == 204

    res = client.put(f"/recipes/{recipe_id}", json={**body, "servings": 4}, headers=user_a)
    assert res.status_code == 200
    assert res.json()["portion_grams"] == 25.0

    res = client.post("/recipes", json={**body, "name": "Pot 2"}, headers=user_a)
    assert res.status_code == 400


# ── USDA outages ──────────────────────────────────────────────────────


@pytest.mark.parametrize("error", [httpx.ReadTimeout, httpx.ConnectError])
def test_usda_unreachable_returns_503(client, user_a, monkeypatch, error):
    async def unreachable(self, request, **kwargs):
        raise error("unreachable", request=request)

    monkeypatch.setattr(httpx.AsyncClient, "send", unreachable)

    search = client.get("/foods/usda/search", params={"q": "banana"}, headers=user_a)
    assert search.status_code == 503
    assert client.post("/foods/usda/1/import", headers=user_a).status_code == 503


# ── Recent foods ─────────────────────────────────────


def _recent(client, headers):
    res = client.get("/foods/recent", headers=headers)
    assert res.status_code == 200
    return res.json()


def _days_ago(days):
    return (date.today() - timedelta(days=days)).isoformat()


def test_recent_foods_rank_by_how_often_and_how_lately(client, user_a, user_b):
    daily, once, old, never = (
        _add_food(name=name) for name in ("Tea", "Cake", "Soup", "Zucchini")
    )
    for days in (1, 2, 3):
        _meal(client, user_a, {"food_id": daily, "quantity": 200, "unit": "ml"}, _days_ago(days))
        # Logged as often, but long ago.
        _meal(client, user_a, {"food_id": old, "quantity": 300, "unit": "g"}, _days_ago(days + 60))
    _meal(client, user_a, {"food_id": once, "quantity": 80, "unit": "g"}, _days_ago(0))
    _meal(client, user_a, {"food_id": never, "quantity": 80, "unit": "g"}, _days_ago(200))

    assert [r["food"]["name"] for r in _recent(client, user_a)] == ["Tea", "Cake", "Soup"]
    assert _recent(client, user_b) == []


def test_recent_foods_remember_the_last_amount(client, user_a):
    food_id = _add_food(name="Rice")
    cup = _add_portion(food_id=food_id, name="1 cup", quantity=1, unit="cup", gram_weight=195)
    _meal(client, user_a, {"food_id": food_id, "quantity": 2, "portion_id": cup}, _days_ago(1))
    # Entered later, but eaten earlier.
    _meal(client, user_a, {"food_id": food_id, "quantity": 90, "unit": "g"}, _days_ago(5))

    [recent] = _recent(client, user_a)
    assert (recent["quantity"], recent["portion_id"]) == (2, cup)

    # The portion is deleted: offer the same weight instead.
    with Session(engine) as session:
        session.delete(session.get(FoodPortion, cup))
        session.commit()
    [recent] = _recent(client, user_a)
    assert (recent["quantity"], recent["unit"], recent["portion_id"]) == (390, "g", None)


def test_recent_foods_leave_out_deleted_and_quick_foods(client, user_a):
    custom = client.post(
        "/foods/custom", json={"name": "Pie", "calories": 300}, headers=user_a
    ).json()["id"]
    quick = _add_food(name="Estimate", kind="quick", user_id=_user_id(client, user_a))
    kept = _add_food(name="Bread")
    meals = [
        _meal(client, user_a, {"food_id": food_id, "quantity": 50, "unit": "g"}, _days_ago(1))
        for food_id in (custom, quick, kept)
    ]
    assert client.delete(f"/foods/custom/{custom}", headers=user_a).status_code in (200, 204)
    assert [r["food"]["name"] for r in _recent(client, user_a)] == ["Bread"]

    client.delete(f"/meals/{meals[2].json()['id']}", headers=user_a)
    assert _recent(client, user_a) == []
