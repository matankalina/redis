---
name: nagle-toggle-command
description: Runtime command to toggle TCP Nagle algorithm on/off for all open sockets
metadata:
  type: design
  date: 2026-06-09
---

# NAGLE Command Design

## Overview

Add new Redis command `NAGLE <on|off>` to toggle TCP Nagle algorithm (TCP_NODELAY socket option) at runtime for all currently open sockets.

**Motivation:** Enable dynamic control of Nagle algorithm without server restart, for network optimization and performance tuning in production.

## Requirements

### Functional Requirements

1. **Command API**
   - Syntax: `NAGLE <on|off>`
   - "on" → enable Nagle (set TCP_NODELAY=0)
   - "off" → disable Nagle (set TCP_NODELAY=1)
   - Returns `+OK` on success

2. **Scope**
   - All client connections in `server.clients` list
   - All listen sockets in `server.ipfd[]` (TCP) and `server.tlsfd[]` (TLS)
   - Replication sockets: NOT included

3. **Execution Model**
   - Synchronous execution (blocks event loop briefly)
   - Fail-fast on first setsockopt error
   - Already-toggled sockets remain changed if command fails mid-way

4. **Error Handling**
   - Invalid arguments (missing arg, bad on/off value) → standard Redis error
   - setsockopt failures → return error to client with errno
   - No logging of errors (client gets indication via response)

### Non-Functional Requirements

- Minimal code change to existing codebase
- No persistent state changes
- Works with TLS and non-TLS connections

## Architecture

### Changes to Core Files

#### `src/server.h`
- Add `nagleCommand()` declaration to `redisCommandTable`
- No new global state needed (uses existing socket tracking)

#### `src/config.c`
- Implement `void nagleCommand(client *c)` function
- Function logic:
  1. Parse argument (expects 2 args total: "NAGLE" + "on"/"off")
  2. Validate on/off value
  3. Convert to TCP_NODELAY flag (0 or 1)
  4. Iterate `server.clients` list:
     - For each client with fd ≥ 0, call setsockopt
     - On first failure, send error to client and return
  5. Iterate listen sockets in `server.ipfd[]`:
     - Call setsockopt on each
     - On first failure, send error to client and return
  6. Iterate listen sockets in `server.tlsfd[]`:
     - Call setsockopt on each
     - On first failure, send error to client and return
  7. Send `+OK` to client on complete success

### Implementation Details

**setsockopt Call:**
```c
int flag = (strcmp(arg, "off") == 0) ? 1 : 0;  // TCP_NODELAY
setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &flag, sizeof(int))
```

**Error Response:**
If setsockopt fails (returns -1), send Redis error response:
```
-ERR Failed to set TCP_NODELAY: [strerror(errno)]
```

**Iteration Order:**
1. Clients first
2. IPv4 listen sockets
3. TLS listen sockets

This order ensures client connections are toggled before accept paths change.

## Testing Strategy

1. **Unit tests:**
   - Invalid argument handling (no arg, bad on/off)
   - Success case with mock sockets

2. **Integration tests:**
   - Connect client, issue NAGLE off, verify TCP_NODELAY changed via tcpdump/ss
   - Connect client after NAGLE off, verify new client inherits setting
   - NAGLE on, verify Nagle re-enabled

3. **Error tests:**
   - Simulate setsockopt failure (EINVAL) and verify error returned

## Backward Compatibility

- New command, no impact on existing commands
- Does not change configuration persistence
- No schema or data structure changes

## Risk Assessment

**Low risk because:**
- Isolated to new command function
- No global state modifications
- setsockopt is idempotent (setting same value twice is safe)
- Fail-fast prevents partial inconsistent state
- Already-changed sockets stay changed (acceptable for network tuning)

**Edge cases handled:**
- Clients connecting/disconnecting during command execution (safe: iterate fresh each time)
- fd=-1 (connections closing) skipped safely
- TLS connections (setsockopt works on underlying TCP)

## Command Registration

Add to `redisCommandTable` in server.c:
```c
{
    "nagle",
    nagleCommand,
    2,                          // arity
    "admin|noscript|fast",      // flags
    NULL,
    0, 0, 0,
    NULL,
    0
}
```

## Success Criteria

1. Command parses arguments correctly
2. All sockets toggled atomically (fail-fast)
3. Client receives +OK or error indication
4. TCP_NODELAY verified changed on actual sockets
5. No crashes or memory leaks during iteration
