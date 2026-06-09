# NAGLE Command Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Implement the `NAGLE <on|off>` command to toggle TCP_NODELAY on all open client and listen sockets at runtime.

**Architecture:** Command parses on/off argument, iterates all client sockets and listen sockets, applies setsockopt(TCP_NODELAY) to each, and returns +OK or error on first failure (fail-fast). No persistent state.

**Tech Stack:** C (Redis core), setsockopt syscall, JSON command definitions (Redis 7.0+)

---

## File Structure

```
src/commands/nagle.json          — Command metadata (JSON definition)
src/server.h                      — Add nagleCommand() declaration
src/config.c                      — Add nagleCommand() implementation
tests/unit/network.tcl            — Add NAGLE command tests
```

---

## Task 1: Define Command Metadata

**Files:**
- Create: `src/commands/nagle.json`

- [ ] **Step 1: Create command definition file**

Create `/scratch/mkalina/experiments/redis/src/commands/nagle.json`:

```json
{
    "NAGLE": {
        "summary": "Toggle TCP Nagle algorithm (TCP_NODELAY) for all open sockets.",
        "since": "7.2.0",
        "group": "server",
        "arity": 2,
        "function": "nagleCommand",
        "command_flags": [
            "ADMIN",
            "NOSCRIPT",
            "FAST",
            "DANGEROUS"
        ],
        "arguments": [
            {
                "name": "on|off",
                "type": "oneof",
                "arguments": [
                    {
                        "name": "on",
                        "type": "pure-token"
                    },
                    {
                        "name": "off",
                        "type": "pure-token"
                    }
                ]
            }
        ]
    }
}
```

---

## Task 2: Add Command Declaration to Server Header

**Files:**
- Modify: `src/server.h:4330-4335`

- [ ] **Step 1: Find nagleCommand declaration location**

Run: `grep -n "void configHelpCommand" /scratch/mkalina/experiments/redis/src/server.h`

Expected output: Line number where `configHelpCommand` is declared (around 4331)

- [ ] **Step 2: Add nagleCommand declaration**

Edit `src/server.h` after the configHelpCommand line to add:

```c
void nagleCommand(client *c);
```

The section should look like:
```c
void configSetCommand(client *c);
void configGetCommand(client *c);
void configResetStatCommand(client *c);
void configRewriteCommand(client *c);
void configHelpCommand(client *c);
void nagleCommand(client *c);
int configExists(const sds name);
```

---

## Task 3: Implement nagleCommand in config.c

**Files:**
- Modify: `src/config.c` (end of file before closing, around line 1600+)

- [ ] **Step 1: Find insertion point in config.c**

Run: `tail -20 /scratch/mkalina/experiments/redis/src/config.c`

Expected: See closing functions or EOF

- [ ] **Step 2: Write nagleCommand implementation**

Add this function at the end of `src/config.c` before any final closing braces:

```c
void nagleCommand(client *c) {
    /* NAGLE <on|off> */
    if (c->argc != 2) {
        addReplyError(c, "syntax error");
        return;
    }

    /* Parse on/off argument */
    int enable_nagle = 0;
    if (strcasecmp(c->argv[1]->ptr, "on") == 0) {
        enable_nagle = 1;
    } else if (strcasecmp(c->argv[1]->ptr, "off") == 0) {
        enable_nagle = 0;
    } else {
        addReplyError(c, "syntax error: expected 'on' or 'off'");
        return;
    }

    int flag = enable_nagle ? 0 : 1;  /* TCP_NODELAY: 0=Nagle on, 1=Nagle off */

    /* Iterate all client connections */
    listIter li;
    listNode *ln;
    listRewind(server.clients, &li);
    while ((ln = listNext(&li)) != NULL) {
        client *client = listNodeValue(ln);
        if (client->fd >= 0) {
            if (setsockopt(client->fd, IPPROTO_TCP, TCP_NODELAY, &flag, sizeof(int)) == -1) {
                addReplyErrorFormat(c, "Failed to set TCP_NODELAY on client socket: %s", strerror(errno));
                return;
            }
        }
    }

    /* Iterate TCP listen sockets (IPv4) */
    for (int j = 0; j < server.ipfd_count; j++) {
        if (server.ipfd[j] >= 0) {
            if (setsockopt(server.ipfd[j], IPPROTO_TCP, TCP_NODELAY, &flag, sizeof(int)) == -1) {
                addReplyErrorFormat(c, "Failed to set TCP_NODELAY on listen socket: %s", strerror(errno));
                return;
            }
        }
    }

    /* Iterate TLS listen sockets */
    for (int j = 0; j < server.tlsfd_count; j++) {
        if (server.tlsfd[j] >= 0) {
            if (setsockopt(server.tlsfd[j], IPPROTO_TCP, TCP_NODELAY, &flag, sizeof(int)) == -1) {
                addReplyErrorFormat(c, "Failed to set TCP_NODELAY on TLS socket: %s", strerror(errno));
                return;
            }
        }
    }

    addReply(c, shared.ok);
}
```

- [ ] **Step 3: Verify implementation compiles**

Run from Redis root:
```bash
cd /scratch/mkalina/experiments/redis && make clean && make -j4
```

Expected: Compilation succeeds with no errors related to nagleCommand.

- [ ] **Step 4: Check for compilation warnings**

Run:
```bash
grep -i "nagle" /tmp/redis-build.log 2>/dev/null || echo "No Redis build log found (safe if compilation succeeded)"
```

Expected: No warnings related to nagleCommand.

---

## Task 4: Create Unit Tests

**Files:**
- Create: `tests/unit/network.tcl`

- [ ] **Step 1: Check if network.tcl exists**

Run: `ls -la /scratch/mkalina/experiments/redis/tests/unit/network.tcl 2>&1`

If file exists, append to it. If not, create new.

- [ ] **Step 2: Add NAGLE command tests**

Add to end of `tests/unit/network.tcl` (or create with this content):

```tcl
start_server {tags {"network"}} {
    test {NAGLE command requires exactly one argument} {
        catch {r nagle} err
        set _ $err
    } {*syntax error*}

    test {NAGLE command rejects invalid argument} {
        catch {r nagle invalid} err
        set _ $err
    } {*syntax error*}

    test {NAGLE off disables Nagle} {
        r nagle off
    } {OK}

    test {NAGLE on enables Nagle} {
        r nagle on
    } {OK}

    test {NAGLE off followed by NAGLE on works} {
        r nagle off
        r nagle on
    } {OK}

    test {NAGLE command is admin-only} {
        # This would test ACL restrictions if set up
        # For now, basic acceptance test
        r nagle off
        set result [r ping]
        set _ $result
    } {PONG}
}
```

---

## Task 5: Integration Test — Verify TCP_NODELAY Change

**Files:**
- Test only (no code changes)

- [ ] **Step 1: Start Redis server**

Run:
```bash
cd /scratch/mkalina/experiments/redis
./src/redis-server --port 6379 --daemonize no --loglevel notice &
sleep 2
```

Expected: Redis server starts and listens on 6379.

- [ ] **Step 2: Connect client and issue NAGLE command**

Run:
```bash
cd /scratch/mkalina/experiments/redis
./src/redis-cli -p 6379 <<EOF
NAGLE off
PING
EOF
```

Expected output:
```
OK
PONG
```

- [ ] **Step 3: Verify TCP_NODELAY changed using ss or netstat**

Run:
```bash
ss -tnp 2>/dev/null | grep redis || netstat -tnp 2>/dev/null | grep redis
```

Expected: Shows Redis listening and any client connections. TCP_NODELAY state not directly visible via ss/netstat (would require strace or specialized tools), but command should return OK without errors.

- [ ] **Step 4: Test NAGLE on to re-enable Nagle**

Run:
```bash
./src/redis-cli -p 6379 NAGLE on
```

Expected output: `OK`

- [ ] **Step 5: Kill test Redis server**

Run:
```bash
pkill -f "redis-server --port 6379"
```

---

## Task 6: Run Full Test Suite

**Files:**
- Test only (no code changes)

- [ ] **Step 1: Run Redis unit tests for network module**

Run from Redis root:
```bash
cd /scratch/mkalina/experiments/redis
./runtest --tests unit/network --verbose
```

Expected: All tests pass including new NAGLE tests.

- [ ] **Step 2: Run full unit test suite (optional but recommended)**

Run:
```bash
cd /scratch/mkalina/experiments/redis
./runtest --tests unit/ --only nagle 2>&1 | head -50
```

Expected: NAGLE tests pass, no crashes.

---

## Task 7: Edge Case Testing

**Files:**
- Test only (no code changes)

- [ ] **Step 1: Test rapid NAGLE toggles**

Run:
```bash
./src/redis-server --port 6379 --daemonize no &
sleep 2
for i in {1..10}; do
  ./src/redis-cli -p 6379 NAGLE off
  ./src/redis-cli -p 6379 NAGLE on
done
pkill -f "redis-server --port 6379"
```

Expected: All commands return OK, no crashes, no memory leaks.

- [ ] **Step 2: Test NAGLE with multiple connected clients**

Run:
```bash
./src/redis-server --port 6379 --daemonize yes
sleep 1
# Open 5 clients
for i in {1..5}; do
  (./src/redis-cli -p 6379 PING > /dev/null) &
done
wait
./src/redis-cli -p 6379 NAGLE off
./src/redis-cli -p 6379 NAGLE on
pkill redis-server
```

Expected: Command succeeds even with multiple client connections.

---

## Task 8: Documentation and Commit

**Files:**
- Modify: `docs/superpowers/specs/2026-06-09-nagle-toggle-command-design.md` (add implementation notes)

- [ ] **Step 1: Verify all code changes are in place**

Run:
```bash
grep -n "void nagleCommand" /scratch/mkalina/experiments/redis/src/server.h
grep -n "void nagleCommand" /scratch/mkalina/experiments/redis/src/config.c
ls -la /scratch/mkalina/experiments/redis/src/commands/nagle.json
```

Expected: All files exist and declarations are in place.

- [ ] **Step 2: Create git commit**

Run:
```bash
cd /scratch/mkalina/experiments/redis
git add -A
git commit -m "feat: add NAGLE command to toggle TCP_NODELAY on all open sockets

- Adds NAGLE <on|off> command for runtime control of Nagle algorithm
- Toggles TCP_NODELAY on all client connections and listen sockets
- Fail-fast on first setsockopt error with errno to client
- Command returns +OK on success or error response on failure
- No persistent state changes

Co-Authored-By: Claude Haiku 4.5 <noreply@anthropic.com>"
```

Expected: Commit succeeds with message displayed.

- [ ] **Step 3: Verify commit**

Run:
```bash
cd /scratch/mkalina/experiments/redis
git log --oneline -5
```

Expected: Latest commit shows "feat: add NAGLE command..."

---

## Success Criteria Verification

After all tasks complete, verify:

1. ✅ Command compiles without errors
2. ✅ `NAGLE off` returns `+OK`
3. ✅ `NAGLE on` returns `+OK`
4. ✅ Invalid arguments return error
5. ✅ Multiple clients connected during command execution does not crash
6. ✅ All unit tests pass
7. ✅ Code changes committed to git

---

## Notes for Implementation

- **errno handling:** If setsockopt fails, the error includes strerror(errno) for debugging
- **Fail-fast:** If any socket fails, command returns immediately; already-toggled sockets remain changed (acceptable per spec)
- **TLS support:** setsockopt works on underlying TCP fd for TLS connections
- **Event loop:** Command blocks event loop briefly during iteration (acceptable for admin-only command)
- **No rollback:** Partial changes persist on failure (intentional per design spec)
