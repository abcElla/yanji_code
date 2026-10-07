import os
from app import models as m
from app.database import Base, SessionLocal, engine
from app.mapper.repository import Mapper
from app.security import hasher


def main():
    password = os.environ.get("DEMO_PASSWORD")
    if not password or not 6 <= len(password) <= 12:
        raise SystemExit("Set DEMO_PASSWORD to a private value of 6 to 12 characters")
    Base.metadata.create_all(engine)
    with SessionLocal() as db:
        repo = Mapper(db)
        lab = repo.one(m.Lab, m.Lab.name == "演示实验室") or repo.add(m.Lab(name="演示实验室"))
        def user(name, display):
            return repo.one(m.User, m.User.username == name) or repo.add(m.User(username=name, password_hash=hasher.hash(password), display_name=display))
        mentor = user("demo_mentor", "演示导师")
        student = user("demo_student", "演示学生")
        mentor.account_role = "mentor"
        for person, role in ((mentor, "mentor"), (student, "student")):
            if not repo.one(m.Membership, m.Membership.lab_id == lab.id, m.Membership.user_id == person.id, m.Membership.role == role):
                repo.add(m.Membership(lab_id=lab.id, user_id=person.id, role=role))
        if not repo.mentor_link(mentor.id, student.id):
            repo.add(m.Mentorship(lab_id=lab.id, mentor_id=mentor.id, student_id=student.id))
        db.commit()
        print(f"Demo users: demo_mentor={mentor.id}, demo_student={student.id}, lab={lab.id}")


if __name__ == "__main__":
    main()
