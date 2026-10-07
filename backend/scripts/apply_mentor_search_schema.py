"""Add the role/name search index without moving or rewriting user accounts."""
from sqlalchemy import inspect
from app import models as m
from app.database import engine


def main():
    with engine.begin() as connection:
        columns = {column["name"] for column in inspect(connection).get_columns("users")}
        if "account_role" not in columns:
            raise SystemExit("Run python -m scripts.apply_mentor_applications_schema first")
        index = next(index for index in m.User.__table__.indexes if index.name == "ix_users_role_status_name")
        index.create(connection, checkfirst=True)
    print("users role/status/name search index is ready")


if __name__ == "__main__":
    main()
