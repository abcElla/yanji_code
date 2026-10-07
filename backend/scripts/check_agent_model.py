"""Check configured model connectivity with synthetic context, without DB changes."""
from app.worker import WorkerFailure, model_result


def main():
    context = {"attempt": 1, "kind": "research_qa", "input": {"question": "没有研究资料时能否得出研究结论？"},
               "allowed_actions": [], "source_versions": [], "business_versions": [],
               "tasks": [], "confirmed_experiments": [], "confirmed_notes": []}
    try:
        result = model_result(context)
    except WorkerFailure as exc:
        raise SystemExit(f"Model check failed: {exc.code}: {exc}") from None
    if result.proposal_drafts or result.result.outcome != "insufficient_evidence":
        raise SystemExit("Model connected, but the empty-evidence check did not pass")
    print("Model connected; structured response and empty-evidence handling verified")


if __name__ == "__main__":
    main()
