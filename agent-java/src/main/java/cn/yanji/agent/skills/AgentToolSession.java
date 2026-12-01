package cn.yanji.agent.skills;

import cn.yanji.agent.backend.BackendClient;
import cn.yanji.agent.backend.Lease;

/** Per-run ThreadLocal binding so SpringAiModelGateway can attach role-scoped @Tool callbacks. */
public final class AgentToolSession {
  private static final ThreadLocal<Session> CURRENT = new ThreadLocal<>();

  public record Session(Lease lease, BackendClient backend, boolean mentorRole) {}

  private AgentToolSession() {}

  public static AutoCloseable open(Lease lease, BackendClient backend, boolean mentorRole) {
    CURRENT.set(new Session(lease, backend, mentorRole));
    return CURRENT::remove;
  }

  public static Session current() {
    return CURRENT.get();
  }
}
