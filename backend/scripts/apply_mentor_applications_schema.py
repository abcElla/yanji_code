"""Add account roles and mentor applications to an existing development database."""
from pathlib import Path
from sqlalchemy import inspect
from app import models as m
from app.database import engine


def main():
    if engine.dialect.name not in {"mysql", "sqlite"}:
        raise SystemExit("This migration supports MySQL and SQLite only")
    with engine.begin() as connection:
        columns = {column["name"] for column in inspect(connection).get_columns("users")}
        if "account_role" not in columns:
            connection.exec_driver_sql("ALTER TABLE users ADD COLUMN account_role VARCHAR(20) NOT NULL DEFAULT 'student'")
        connection.exec_driver_sql("UPDATE users SET account_role = 'mentor' WHERE EXISTS (SELECT 1 FROM memberships WHERE memberships.user_id = users.id AND memberships.role = 'mentor')")
        if engine.dialect.name == "mysql":
            sql = (Path(__file__).resolve().parents[1] / "sql" / "003_mentor_applications.sql").read_text(encoding="utf-8")
            connection.exec_driver_sql(sql.strip().rstrip(";"))
        else:
            m.MentorApplication.__table__.create(connection, checkfirst=True)
    print("users.account_role and mentor_applications table are ready")


if __name__ == "__main__":
    main()
