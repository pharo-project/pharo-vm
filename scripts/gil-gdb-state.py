# GIL live-state dumper for a paused Pharo VM (--gil-worker), x86_64 LP64.
#
# Usage inside gdb (process stopped, all threads stopped):
#   source scripts/gil-gdb-state.py
#   gil-state
#
# Field offsets mirror build/generated/64/vm/include/vmCallback.h.
# Regenerate the offsets if the VMGILContext/VMCallbackContext layouts change.

import gdb
import struct

GIL_OFFSETS = {
    "savedSuspendedProcess": 424,
    "savedSuspendedContext": 432,
    "callbackRestoreProcess": 440,
    "savedNewMethod": 448,
    "attachCount": 456,
    "sessionState": 464,
    "handoffState": 472,
    "ownerState": 480,
    "task": 488,
    "deferredProcess": 496,
    "previousContext": 504,
    "activeCallbackContext": 512,
    "attachedThreadId": 520,
    "waitingThreadId": 528,
    "resumeSemaphore": 536,
    "detachSemaphore": 544,
    "detachPolicy": 552,
    "pendingReason": 560,
    "activeCalloutDepth": 568,
    "primitiveCalloutActive": 576,
    "directCallbackCount": 584,
    "directCallbackTopLevelCount": 592,
    "directCallbackReattachCount": 600,
    "directCallbackCloneCount": 608,
    "directCallbackStickyCount": 616,
    "retainedDirectCallbackProcess": 624,
    "retainedNestedDirectCallbackProcess": 632,
    "directCallbackMaxAttachCount": 640,
    "directCallbackSchedulerEscapeCount": 648,
    "directCallbackLastSchedulerEscapeSource": 656,
    "lastDirectCallbackLeaveUsecs": 664,
    "nextRegisteredContext": 672,
}

CALLBACK_OFFSETS = {
    "savedProcess": 48,
    "savedVMThreadId": 56,
    "activeGILContext": 64,
    "previousGILContext": 72,
    "savedCallbackProcess": 80,
    "savedCallbackSuspendedContext": 88,
    "savedCallbackNewMethod": 96,
    "interruptedProcessWasScheduled": 104,
    "interruptedProcessHasNativeContinuation": 112,
    "callbackSchedulingEnabled": 120,
    "previousCallbackContext": 128,
}

SESSION_STATES = {1: "PREPARED", 2: "ATTACHED", 3: "DETACHED",
                  4: "REATTACH_REQUESTED", 5: "LEAVING", 6: "CLOSED",
                  7: "ATTACHED_IDLE", -1: "BROKEN"}

OWNER_STATES = {1: "VM", 2: "HANDOFF_PENDING", 3: "WORKER_OWNS",
                4: "CLOSED", 5: "BROKEN"}

HANDOFF_STATES = {0: "NONE", 1: "IN_PROGRESS", 2: "WORKER_EXECUTING",
                  3: "CLEARED", -1: "FAILED"}


def read_u64(addr):
    if addr == 0:
        return 0
    inf = gdb.selected_inferior()
    data = inf.read_memory(addr, 8)
    return struct.unpack("<Q", data.tobytes())[0]


def read_s64(addr):
    if addr == 0:
        return 0
    inf = gdb.selected_inferior()
    data = inf.read_memory(addr, 8)
    return struct.unpack("<q", data.tobytes())[0]


def addr_of(symbol):
    try:
        value = gdb.parse_and_eval("(unsigned long)%s" % symbol)
        return int(value)
    except gdb.error:
        return None


class GilState(gdb.Command):
    """Print the GIL ownership state of the paused VM."""

    def __init__(self):
        super(GilState, self).__init__("gil-state", gdb.COMMAND_USER)

    def invoke(self, argument, from_tty):
        out = []
        for name in ("gilActiveContext", "gilPendingContext", "gilPendingTask",
                     "gilOwnerState", "gilHandoffSemaphore",
                     "gilHandbackSemaphore", "gilDirectCallbackProcess",
                     "gilRegisteredContexts"):
            value = addr_of(name)
            out.append("%-28s 0x%lx" % (name, value if value is not None else 0))

        active = addr_of("gilActiveContext")
        pending = addr_of("gilPendingContext")

        def dump_context(label, base):
            if not base:
                return
            out.append("-- %s @ 0x%lx --" % (label, base))
            for field, offset in GIL_OFFSETS.items():
                value = read_s64(base + offset)
                rendered = str(value)
                if field == "sessionState":
                    rendered = "%d (%s)" % (value, SESSION_STATES.get(value, "?"))
                elif field == "ownerState":
                    rendered = "%d (%s)" % (value, OWNER_STATES.get(value, "?"))
                elif field == "handoffState":
                    rendered = "%d (%s)" % (value, HANDOFF_STATES.get(value, "?"))
                elif value != 0:
                    rendered = "%d (0x%lx)" % (value, value)
                out.append("  %-40s %s" % (field, rendered))

            chain = read_u64(base + GIL_OFFSETS["activeCallbackContext"])
            depth = 0
            while chain and depth < 16:
                out.append("  callback[%d] @ 0x%lx:" % (depth, chain))
                for field, offset in CALLBACK_OFFSETS.items():
                    value = read_s64(chain + offset)
                    rendered = str(value)
                    if value != 0 and field in (
                            "savedProcess", "savedCallbackProcess",
                            "savedCallbackSuspendedContext",
                            "savedCallbackNewMethod"):
                        rendered = "0x%lx" % value
                    out.append("    %-42s %s" % (field, rendered))
                chain = read_u64(chain + CALLBACK_OFFSETS["previousCallbackContext"])
                depth += 1

        dump_context("activeGILContext", active)
        dump_context("pendingGILContext", pending)

        registered = addr_of("gilRegisteredContexts")
        index = 0
        while registered and index < 64:
            if registered not in (active, pending):
                dump_context("registeredGILContext[%d]" % index, registered)
            else:
                out.append("-- registeredGILContext[%d] @ 0x%lx (shown above) --" % (index, registered))
            registered = read_u64(registered + GIL_OFFSETS["nextRegisteredContext"])
            index += 1
        print("\n".join(out))

        for thread in gdb.selected_inferior().threads():
            if thread.is_stopped():
                thread.switch()
                frame = gdb.newest_frame()
                out2 = ["\nThread %s:" % thread.num]
                for i in range(0, 12):
                    if frame is None:
                        break
                    name = frame.name()
                    out2.append("  #%d %s (%s)" % (
                        i, name if name else "?", frame.pc()))
                    frame = frame.older()
                print("\n".join(out2))


GilState()
