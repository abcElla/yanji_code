"""Apply the additive stage-submission table migration to the configured MySQL DB."""
from pathlib import Path
from app.database import engine


def main():
    if engine.dialect.name != "mysql":
        raise SystemExit("This migration is intended for the configured MySQL database")
    sql = (Path(__file__).resolve().parents[1] / "sql" / "002_stage_submissions.sql").read_text(encoding="utf-8")
    statement = sql[sql.index("CREATE TABLE IF NOT EXISTS"):].strip().rstrip(";")
    with engine.begin() as connection:
        connection.exec_driver_sql(statement)
    print("stage_submissions table is ready")


if __name__ == "__main__":
    main()
