# Minimal Spur 64-bit heap reader for cores/live gdb sessions.
#   source scripts/gil-gdb-heap.py
#   st-obj <oop>          class name and first slots
#   st-process <oop>      process slots, list owner, suspended context chain
#   st-scheduler          active process and runnable lists
import gdb
import struct

def u64(addr):
    return struct.unpack("<Q", gdb.selected_inferior().read_memory(addr, 8).tobytes())[0]

def header(oop):
    return u64(oop)

def class_index(oop):
    return header(oop) & 0x3FFFFF

def num_slots(oop):
    n = (header(oop) >> 56) & 0xFF
    if n == 255:
        n = u64(oop - 8) & 0x00FFFFFFFFFFFFFF
    return n

def fmt(oop):
    return (header(oop) >> 24) & 0x1F

def slot(oop, i):
    return u64(oop + 8 + 8 * i)

def is_imm(oop):
    return (oop & 7) != 0

def glob(name):
    return int(gdb.parse_and_eval("(unsigned long)%s" % name))

def class_of_index(idx):
    hidden = glob("hiddenRootsObj")
    page = slot(hidden, idx >> 10)
    return slot(page, idx & 1023)

def bytes_of(oop):
    n = num_slots(oop) * 8 - (fmt(oop) & 7)
    return gdb.selected_inferior().read_memory(oop + 8, n).tobytes()

def symbol_text(oop):
    try:
        if is_imm(oop) or oop == 0:
            return None
        if fmt(oop) < 16:
            return None
        b = bytes_of(oop)
        if all(32 <= c < 127 for c in b) and len(b) > 0:
            return b.decode()
    except Exception:
        return None
    return None

def class_name_of_class(cls):
    for i in range(4, 10):
        try:
            t = symbol_text(slot(cls, i))
        except Exception:
            t = None
        if t:
            return t
    # metaclass: thisClass is slot 5/6
    for i in range(4, 8):
        try:
            inner = slot(cls, i)
            for j in range(4, 10):
                t = symbol_text(slot(inner, j))
                if t:
                    return t + " class"
        except Exception:
            pass
    return "?"

def class_name(oop):
    if is_imm(oop):
        return "SmallInteger(%d)" % (oop >> 3) if (oop & 7) == 1 else "immediate"
    try:
        return class_name_of_class(class_of_index(class_index(oop)))
    except Exception as e:
        return "<bad: %s>" % e

def describe(oop):
    if oop == 0:
        return "0"
    if is_imm(oop):
        return "%s" % class_name(oop)
    t = symbol_text(oop)
    if t is not None and class_name(oop) in ("ByteSymbol", "ByteString"):
        return "0x%x %s %r" % (oop, class_name(oop), t)
    return "0x%x %s" % (oop, class_name(oop))

class StObj(gdb.Command):
    def __init__(self):
        super().__init__("st-obj", gdb.COMMAND_USER)
    def invoke(self, arg, tty):
        oop = int(gdb.parse_and_eval(arg))
        print("%s fmt=%d slots=%d" % (describe(oop), fmt(oop), num_slots(oop)))
        if fmt(oop) < 6:
            for i in range(min(num_slots(oop), 12)):
                print("  [%d] %s" % (i, describe(slot(oop, i))))

def print_context_chain(ctx, limit=40):
    # Context: sender(0) pc(1) stackp(2) method(3) closureOrNil(4) receiver(5)
    n = 0
    while ctx and not is_imm(ctx) and n < limit:
        sender = slot(ctx, 0)
        method = slot(ctx, 3)
        receiver = slot(ctx, 5)
        sel = "?"
        try:
            # CompiledMethod: last literal is the class binding, penultimate the selector or AdditionalMethodState
            hdr = slot(method, 0)
            nlits = (hdr >> 3) & 0x7FFF
            pen = slot(method, nlits - 1)
            sel = symbol_text(pen) or describe(pen)
            if not symbol_text(pen):
                # AdditionalMethodState: selector at slot 1
                sel = symbol_text(slot(pen, 1)) or sel
        except Exception:
            pass
        married = (sender & 7) == 1
        print("    ctx 0x%x %s>>%s%s" % (ctx, class_name(receiver), sel, "  (married: frame on stack page)" if married else ""))
        if married:
            break
        ctx = sender
        n += 1

class StProcess(gdb.Command):
    def __init__(self):
        super().__init__("st-process", gdb.COMMAND_USER)
    def invoke(self, arg, tty):
        p = int(gdb.parse_and_eval(arg))
        print("process %s" % describe(p))
        for i, name in enumerate(("nextLink", "suspendedContext", "priority", "myList", "threadId", "effectiveProcess", "name")):
            if i < num_slots(p):
                v = slot(p, i)
                print("  %-16s %s" % (name, describe(v)))
        ml = slot(p, 3)
        if ml and not is_imm(ml) and num_slots(ml) >= 2:
            print("  myList first=%s last=%s" % (describe(slot(ml, 0)), describe(slot(ml, 1))))
            if num_slots(ml) > 2:
                print("  myList[2]=%s" % describe(slot(ml, 2)))
        print_context_chain(slot(p, 1))

StObj()
StProcess()
