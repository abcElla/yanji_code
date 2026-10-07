from collections.abc import Generator
from sqlalchemy import create_engine, event
from sqlalchemy.engine import URL
from sqlalchemy.orm import DeclarativeBase, Session, sessionmaker
from app.config import settings


class Base(DeclarativeBase):
    pass


if settings.mysql_user:
    if not settings.mysql_host or settings.mysql_password is None:
        raise ValueError("MYSQL_HOST and MYSQL_PASSWORD are required when MYSQL_USER is set")
    database_url = URL.create(
        "mysql+pymysql",
        username=settings.mysql_user,
        password=settings.mysql_password.get_secret_value(),
        host=settings.mysql_host,
        port=settings.mysql_port,
        database=settings.mysql_database,
        query={"charset": "utf8mb4"},
    )
else:
    database_url = settings.database_url

engine = create_engine(database_url, connect_args={"check_same_thread": False} if str(database_url).startswith("sqlite") else {}, pool_pre_ping=True)
if engine.dialect.name == "mysql":
    @event.listens_for(engine, "connect")
    def set_utc_session(connection, _):
        with connection.cursor() as cursor:
            cursor.execute("SET time_zone = '+00:00'")

SessionLocal = sessionmaker(bind=engine, expire_on_commit=False)


def get_db() -> Generator[Session, None, None]:
    with SessionLocal() as session:
        yield session
