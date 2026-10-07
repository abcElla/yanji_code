import pytest

from scripts import run_worker


@pytest.mark.parametrize("arguments", [[], ["--only", "files"]])
def test_file_worker_entrypoint_consumes_only_ingestion(monkeypatch, arguments):
    monkeypatch.setattr("sys.argv", ["run_worker", *arguments])
    monkeypatch.setattr(run_worker, "setup_logging", lambda kind: None)
    class Monitor:
        def __init__(self, kind): pass
        def __enter__(self): return self
        def __exit__(self, *args): pass
    monkeypatch.setattr(run_worker, "WorkerMonitor", Monitor)
    def consume(event_types):
        assert isinstance(event_types, tuple)
        assert event_types == ("paper.ingest_requested",)
        raise KeyboardInterrupt
    monkeypatch.setattr(run_worker, "process_once", consume)
    with pytest.raises(KeyboardInterrupt):
        run_worker.main()
