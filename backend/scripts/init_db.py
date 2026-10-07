from app.database import Base, engine
import app.models  # noqa: F401

if __name__ == "__main__":
    Base.metadata.create_all(engine)
    print("Database tables created (development bootstrap only).")
