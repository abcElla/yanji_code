"""Verify the configured database without printing its password or connection URL."""
from sqlalchemy import text
from app.database import engine


def main():
    if engine.dialect.name != "mysql":
        print("MySQL is not configured. Set MYSQL_USER and MYSQL_PASSWORD in .env first.")
        raise SystemExit(1)
    try:
        with engine.connect() as conn:
            conn.execute(text("SELECT 1"))
            database = conn.execute(text("SELECT DATABASE()")).scalar_one()
            count = conn.execute(text("SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = DATABASE()")).scalar_one()
            print(f"MySQL connection OK: database={database}, tables={count}")
    except Exception as exc:
        print(f"Database connection failed: {type(exc).__name__}. Check .env, MySQL service, account permissions, and database name.")
        raise SystemExit(1) from None


if __name__ == "__main__":
    main()
