from sqlalchemy import inspect, text
from sqlmodel import create_engine

import src.models  # noqa: F401  (registers the tables)
from src import database


def test_startup_upgrades_an_existing_database(tmp_path, monkeypatch):
    engine = create_engine(f"sqlite:///{(tmp_path / 'old.db').as_posix()}")
    monkeypatch.setattr(database, "engine", engine)
    database.create_db_and_tables()

    # Rebuild the schema as it was before these columns existed, with data in it
    with engine.begin() as conn:
        conn.execute(text("ALTER TABLE foodportion DROP COLUMN deleted_at"))
        conn.execute(text("ALTER TABLE workoutsession DROP COLUMN notes"))
        conn.execute(
            text(
                "INSERT INTO foodportion (food_id, name, quantity, unit, gram_weight)"
                " VALUES (1, 'bowl', 1, 'bowl', 200)"
            )
        )

    database.create_db_and_tables()

    def columns(table):
        return {c["name"] for c in inspect(engine).get_columns(table)}

    assert "deleted_at" in columns("foodportion")
    assert "notes" in columns("workoutsession")
    with engine.connect() as conn:
        row = conn.execute(text("SELECT name, deleted_at FROM foodportion")).one()
    assert tuple(row) == ("bowl", None)
    engine.dispose()
