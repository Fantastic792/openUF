"""Feature table: flip one controller setting at a time, see what openUF does with it, put it back."""
import datetime
import glob
import json
import os
import re
import time

from labtest import catalog, fixtures, push, report, results, snapshot, unifi
from labtest.safety import heal, plug, proof

PUSH_WAIT = 25  # seconds for the controller's push to reach openUF
APPLY_WAIT = 60  # seconds for openUF to apply it (state.json cfgversion)
POLL = 5
SETTLE = 30  # seconds the router may take to go quiet after an apply
BACK_WAIT = 70  # seconds the put-back may take: openUF's l2guard resyncs its VAP list once a minute
BATCH = 20  # rows that sent nothing last time, flipped together
RESULTS = ("broken", "ignored", "not_covered", "not_sent", "works")
LUA_ERR = "traceback|attempt to (index|call|compare|perform|concatenate)|lua: "
STATE = "/etc/openuf/state.json"
REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
NO_PUSH = {"cfgversion": None, "keys": {}}
# known noise, labelled not judged (findings.md): an 802.11r key-holder line (F4), the l2guard drop rule (F2)
KNOWN = [(re.compile(r"[ .+-]r[01]kh="), "known: F4 (controller made a new roaming key)"),
         # l2guard's BGA drop and its VLAN-tag drop (`ether type vlan`, listed as 8021q) move together
         (re.compile(r"^nft: .*ether (daddr 01:80:c2:00:00:00|type 8021q) drop"), "known: F2 (l2guard rebuilt late)")]


def _known(lines):
    """The labels when every line is known noise, else None."""
    hits = [next((note for rx, note in KNOWN if rx.search(x)), None) for x in lines]
    return None if None in hits else sorted(set(hits))


def _note(r, extra):
    r["note"] = "; ".join(x for x in (r["note"], *extra) if x)


class CutOff(Exception):
    """The target stopped answering during a row."""


class PutBackFailed(Exception):
    """The controller did not take the old value back: the run must stop."""


def _journal(conf):
    return os.path.join(conf["results_dir"], "table-pending.json")


def _write_journal(conf, entry):
    os.makedirs(conf["results_dir"], exist_ok=True)
    with open(_journal(conf), "w") as f:
        json.dump(fixtures.scrub(entry), f)


def _drop_journal(conf):
    if os.path.exists(_journal(conf)):
        os.remove(_journal(conf))


def _applied(t):
    try:
        return json.loads(t.ssh(f"cat {STATE}")[1]).get("cfgversion")
    except (ValueError, AttributeError):
        return None


def _pid(t):
    return t.ssh("pgrep -f '^lua inform.lua'")[1].strip() or None  # ^: not the ssh shell holding this line


def _errors(t, mark):
    out = t.ssh(f"logread | sed -n '/{mark}/,$p' | grep -iE '{LUA_ERR}'", timeout=30)[1]
    return out.strip().splitlines()[:3]


def _alive(t):
    if not t.reachable():
        raise CutOff()


def _snap(env):
    """A snapshot once the router is quiet: openUF writes cfgversion before the WiFi interfaces and their
    nft/tc rules are back, so wait for two equal snapshots in a row (at most SETTLE s)."""
    try:
        a = snapshot.take(env["t"])
        for _ in range(SETTLE // POLL):
            time.sleep(POLL)
            b = snapshot.take(env["t"])
            if not snapshot.diff(a, b, env.get("ignore", frozenset())):
                return b
            a = b
        return a
    except RuntimeError:
        _alive(env["t"])
        raise


def _new_push(env, base):
    """The first push newer than `base` that sends something different, or None after push_wait."""
    for _ in range(max(1, env["push_wait"] // POLL)):
        time.sleep(POLL)
        p = push.pushes(env["t"])
        if p and p[-1]["cfgversion"] != base["cfgversion"] and push.sent(base, p[-1]):
            return p[-1]
    return None


def _wait_applied(env, p):
    for _ in range(max(1, env["apply_wait"] // POLL)):
        if _applied(env["t"]) == p["cfgversion"]:
            return True
        time.sleep(POLL)
    return False


def _health(env, pid, mark):
    t = env["t"]
    _alive(t)
    if t.ssh("/etc/init.d/openuf running")[0] != 0:
        return "openuf not running"
    if _pid(t) != pid:
        return f"openuf restarted (pid {pid} -> {_pid(t)})"
    errs = _errors(t, mark)
    return f"lua error in log: {errs[0]}" if errs else ""


def _locate(env, obj):
    """(PUT path, current object): a ring-2 kind is its fixture; a port setting is row_port's override entry,
    with the device's whole port_overrides list under "port_overrides"."""
    t, ctl = env["t"], env["ctl"]
    if obj in catalog.RING2:
        return fixtures.make(ctl, obj, env["conf"], t.host)
    if obj == catalog.PORTS:
        loc = ctl.locate("Device", t.host, env["wlan"])
        if loc is None:
            return None
        lst = loc[1].get("port_overrides") or []
        cur = next((p for p in lst if p.get("port_idx") == env["conf"]["row_port"]), {})
        return loc[0], dict(cur, port_overrides=lst)
    return ctl.locate(obj, t.host, env["wlan"])


def _result(row):
    return {"name": row["name"], "result": "not_covered", "note": "", "sent": [], "changed": [], "also_changed": [],
            "secs": 0, "needs": row.get("needs", "vm")}


def _plan(env, row):
    """(PUT path, the flipped fields, the old fields) for a row, or the reason it is not covered."""
    if row["risk"].startswith("skip"):
        return row["risk"][len("skip: "):]
    port = row["obj"] == catalog.PORTS
    if port and not env["conf"].get("row_port"):
        return "skip: no row_port"
    try:
        loc = _locate(env, row["obj"])
    except unifi.Refused as e:
        return f"no fixture: {e}"
    if loc is None:
        return "the site has no such object"
    path, cur = loc
    if row.get("set"):
        new = row["set"](cur)
    else:
        v = catalog.flip(row["field"], cur.get(row["key"]))
        new = None if v is None else {row["key"]: v}
    if not new:
        return "not set on this object"
    if port:  # the device takes the whole list: row_port's entry with the flip; back goes the list as it was
        new = {"port_overrides": [{"port_idx": env["conf"]["row_port"], **new}]}
        old = {"port_overrides": cur["port_overrides"]}
    else:
        # every known field goes back, not only the flipped one: the controller changes others on its own
        # (enhanced_iot narrows wlan_band, setting_preference resets minrate). x_* secrets are never sent or stored.
        old = {k: cur[k] for k in row.get("keys", []) if k in cur and not k.startswith("x_")}
        old.update({k: cur.get(k, False) for k in new})  # an absent flipped key goes back as False
    return path, new, old


def one(env, row):
    t, ctl, start = env["t"], env["ctl"], time.monotonic()
    r = _result(row)

    def done(result, note=""):
        r.update(result=result, note=note, secs=round(time.monotonic() - start))
        return r

    plan = _plan(env, row)
    if isinstance(plan, str):
        return done("not_covered", plan)
    path, new, old = plan
    _write_journal(env["conf"], {"path": path, "old": old})
    stamp = f"row {row['name']} {int(time.time())}"
    t.ssh(f"logger -t labtest '{stamp}'")
    base = (push.pushes(t) or [env["base"]])[-1]
    before, pid = _snap(env), _pid(t)
    radios = _radios(ctl, row)
    try:
        ctl.put(path, new)
    except unifi.Refused as e:
        _drop_journal(env["conf"])
        return done("not_covered", str(e))
    pushed, cut = None, False
    try:
        # fields the controller rewrote itself (enhanced_iot narrows wlan_band): a router change may be theirs
        now = (_locate(env, row["obj"]) or (path, {}))[1]
        r["also_changed"] = sorted(k for k, v in old.items() if k not in new and now.get(k, False) != v)
        pushed = _new_push(env, base)
        if pushed is None:
            return done("not_sent")
        r["sent"] = push.sent(base, pushed)
        if not _wait_applied(env, pushed):
            _alive(t)
            return done("broken", f"push not applied in {env['apply_wait']} s")
        after = _snap(env)
        r["changed"] = snapshot.diff(before, after, env["ignore"])
        bad = _health(env, pid, f"labtest: {stamp}")
        if bad:
            return done("broken", bad)
        if not r["changed"]:
            return done("ignored")
        if row.get("check"):
            ok, why = row["check"](snapshot.bss(after, env["wlan"]), new)
            return done("works") if ok else done("broken", f"check failed: {why}")
        if _known(r["changed"]):  # a before-snapshot inside the F2 gap: the setting itself did nothing
            return done("ignored", "; ".join(_known(r["changed"])))
        return done("not_covered", "router changed, no check yet")
    except CutOff:
        cut = True
        raise
    finally:
        _put_back(env, row, r, path, old, pushed, before, cut, radios)
        r["secs"] = round(time.monotonic() - start)


def _radios(ctl, row):
    """Every AP's radio_table before a row that is not a Device row. The controller rewrites them itself:
    iot_channel_lock sets 2.4 GHz to 6 on every AP of the site, and its put-back sets Auto, not the channel
    that was there (lab, 2026-11-28). shortcut: not in the journal, so a run that dies mid-row leaves them."""
    if row["obj"] == "Device":
        return {}
    return {d["_id"]: d["radio_table"] for d in ctl.devices() if d.get("radio_table")}


def _radios_back(ctl, r, radios):
    now = {d["_id"]: d.get("radio_table") for d in ctl.devices() if "_id" in d}  # a pending AP has no _id
    moved = [i for i, rt in radios.items() if i in now and now[i] != rt]
    for i in moved:
        ctl.put(f"rest/device/{i}", {"radio_table": radios[i]})
    if moved:  # a router change in this row may be the controller's radio rewrite, not the setting
        r["also_changed"] = sorted(set(r["also_changed"]) | {"Device.radio_table"})


def _controller_back(env, name, puts, r, radios):
    """The old values back on the controller, and read back. puts: [(obj, path, old)]."""
    ctl = env["ctl"]
    try:
        for _, path, old in puts:
            ctl.put(path, old)
        if radios:
            _radios_back(ctl, r, radios)
        held = [_locate(env, obj) for obj, _, _ in puts]
    except Exception as e:  # noqa: BLE001 -- any failure here leaves the setting flipped
        raise PutBackFailed(f"{name}: put-back failed: {e}") from None
    if any(now is None or any(now[1].get(k, False) != v for k, v in old.items())
           for now, (_, _, old) in zip(held, puts)):
        raise PutBackFailed(f"{name}: put-back failed: the controller still holds the new value")


def _not_back(env, before):
    """What on the router still differs from `before`, once it had its time to go back."""
    gone = snapshot.diff(before, _snap(env), env["ignore"])
    for _ in range(BACK_WAIT // (2 * POLL)):  # each round: a sleep plus a _snap of at least one POLL
        if not gone:
            break
        time.sleep(POLL)
        gone = snapshot.diff(before, _snap(env), env["ignore"])
    return gone


def _put_back(env, row, r, path, old, pushed, before, cut, radios=None):
    ctl = env["ctl"]
    _controller_back(env, row["name"], [(row["obj"], path, old)], r, radios)
    if cut:
        return  # the router side is set right by the heal and the reconnect
    if pushed is not None:
        back = _new_push(env, pushed)
        if back is not None:
            _wait_applied(env, back)
        env["base"] = back or pushed
    if radios:  # again: the controller rewrites AP after AP, some only after the push (the 6401, 2026-11-28)
        try:
            _radios_back(ctl, r, radios)
        except Exception as e:  # noqa: BLE001 -- an AP left on the controller's channel
            raise PutBackFailed(f"{row['name']}: radio_table put-back failed: {e}") from None
    gone = _not_back(env, before)
    if gone and _known(gone):
        _note(r, _known(gone))
    elif gone:
        r.update(result="broken", back=gone, note="; ".join(x for x in (r["note"], f"did not go back: {gone[:3]}") if x))
    _drop_journal(env["conf"])


def _batches(conf, rows, batch):
    """The rows that sent nothing when a finished run last had them, in groups of at most BATCH. A group takes
    rows from all over the list, so few of them share an object."""
    last = {}
    if batch:
        for p in sorted(glob.glob(os.path.join(conf["results_dir"], "table-*-2*-*.json")), key=os.path.getmtime):
            with open(p) as f:
                d = json.load(f)
            if d.get("finished"):
                last.update({r["name"]: r["result"] for r in d["rows"]})
    quiet = sorted((r for r in rows if last.get(r["name"]) == "not_sent" and r["obj"] != catalog.PORTS),
                   key=lambda r: r["obj"])
    n = -(-len(quiet) // BATCH)
    return [quiet[i::n] for i in range(n)]


def _batch(env, rows):
    """Flip all of `rows`, wait once, put them back: (a result per row, "") when the controller sent nothing and
    the router did not move, else (None, what moved)."""
    t, ctl, start = env["t"], env["ctl"], time.monotonic()
    out, held, base = [_result(row) for row in rows], {}, env["base"]
    before, radios = _snap(env), _radios(ctl, {"obj": None})
    try:
        for row, r in zip(rows, out):
            plan = _plan(env, row)
            if isinstance(plan, str):
                r["note"] = plan
                continue
            path, new, old = plan
            old = {**old, **(held[path][2] if path in held else {})}  # the value from before the first flip wins
            _write_journal(env["conf"], {"batch": [{"path": p, "old": o} for _, p, o in
                                                   {**held, path: (row["obj"], path, old)}.values()]})
            try:
                ctl.put(path, new)
            except unifi.Refused as e:
                r["note"] = str(e)
                continue
            held[path] = (row["obj"], path, old)
            r["result"] = "not_sent"
        pushed = _new_push(env, base)
    finally:
        _controller_back(env, f"batch {', '.join(r['name'] for r in rows)}", list(held.values()),
                         {"also_changed": []}, radios)
        _drop_journal(env["conf"])
    moved = snapshot.diff(before, _snap(env), env["ignore"])
    seen = push.pushes(t)  # the last few, also from before this batch: only those after `base` count
    after = 1 + max([i for i, p in enumerate(seen) if p["cfgversion"] == base["cfgversion"]], default=-1)
    sent = push.sent(base, pushed) if pushed else next(filter(None, (push.sent(base, p) for p in seen[after:])), [])
    if not sent and (not moved or _known(moved)):
        for r in out:
            r["secs"] = round((time.monotonic() - start) / len(rows))
        return out, ""
    env["base"] = _baseline(env)
    gone = _not_back(env, before)
    if gone and not _known(gone):
        raise PutBackFailed(f"batch {', '.join(r['name'] for r in rows)}: put-back failed: the router did not go "
                            f"back: {gone[:3]}")
    return None, f"sent: {'; '.join(sent[:3])}" if sent else f"router changed: {'; '.join(moved[:3])}"


def _run_batches(env, out, batches, save):
    """Run the batches; the names of the rows that are done."""
    names, todo = set(), list(batches)
    while todo:
        b = todo.pop(0)
        try:
            res, why = _batch(env, b)
        except PutBackFailed as e:
            out["stopped"] = str(e)
        except CutOff:
            (why, out["stopped"]), res = _recover(env), None
        if out["stopped"]:
            out["rows"].append(dict(_result(b[0]), name=f"batch of {b[0]['name']}", result="broken",
                                    note=out["stopped"]))
            save()
            break
        if res:
            names |= {r["name"] for r in res}
            out["rows"] += fixtures.scrub(res)
        else:
            out.setdefault("reruns", []).append(fixtures.scrub({"rows": [r["name"] for r in b], "why": why}))
            if len(b) > 2:  # half of it is quiet more often than not; a pair costs the same as two rows alone
                todo[:0] = [b[:len(b) // 2], b[len(b) // 2:]]
        save()
    return names


def _baseline(env, tries=3):
    """One force_push there and back: the push every row compares against.

    A target that just rebooted (the safety stage's last plug cut, 2026-11-29 and -30) can miss
    the first push while the controller still lists it as connected: wait for it and push again.
    """
    path, w = env["ctl"].locate("WlanConf", env["t"].host, env["wlan"])
    base = (push.pushes(env["t"]) or [NO_PUSH])[-1]
    for _ in range(2):
        for _ in range(tries):
            env["ctl"].force_push(w["_id"])
            p = _new_push(env, base)
            if p is not None:
                break
            plug._connected(env["t"], env["ctl"])
        else:
            raise RuntimeError("table: no push reached openUF at the start")
        _wait_applied(env, p)
        base = p
    return base


def _rest(env):
    a = _snap(env)
    time.sleep(15)
    return snapshot.volatile(a, _snap(env))


def _recover(env):
    """After a cut-off row. Returns (row note, why the run stops or None)."""
    t, ctl = env["t"], env["ctl"]
    if not t.wait(up=True, secs=proof.LIMIT + 240):
        return "cut off, did not come back", "a cut-off target did not come back"
    note = "cut off, healed by the timer" if heal.healed(t) else "cut off, came back by itself"
    if t.kind == "hw":
        return note, "cut off on hardware (the stop rule)"
    heal.disarm(t)
    proof._openuf_back(t)
    plug._connected(t, ctl)
    push.on(t)
    heal.arm(t)
    env["base"] = _baseline(env)
    return note, None


def _finish(conf, out):
    c = {k: 0 for k in RESULTS}
    for r in out["rows"]:
        c[r["result"]] += 1
    out["counts"] = c
    out["pass"] = out["finished"] and not c["broken"]


def run(conf, t, ctl, rows, push_wait=PUSH_WAIT, apply_wait=APPLY_WAIT, batch=True):
    ctl.login()
    jp = _journal(conf)
    if os.path.exists(jp):  # a run died mid-row: its setting goes back before anything else
        with open(jp) as f:
            j = json.load(f)
        for e in j.get("batch", [j]):
            try:
                ctl.put(e["path"], e["old"])
            except unifi.Refused as err:
                if "api.err.IdInvalid" not in str(err):
                    raise
                # the object is gone (a fixture the clean-up deleted): nothing left to put back
        os.remove(jp)
    fixtures.clean(ctl, conf)  # a dead run's ties and fixtures go too
    env = {"conf": conf, "t": t, "ctl": ctl, "wlan": conf["row_wlan"], "push_wait": push_wait,
           "apply_wait": apply_wait}
    out = {"pass": False, "finished": False, "stopped": None, "counts": {}, "rows": []}

    def save():
        _finish(conf, out)
        results.save(conf, "table", out)

    batches = _batches(conf, rows, batch)
    push.on(t)
    heal.arm(t)
    try:
        with heal.Knocker(t):
            for obj in sorted({r["obj"] for r in rows} & set(catalog.RING2)):  # made and tied before the baseline
                try:
                    fixtures.make(ctl, obj, conf, t.host)
                except unifi.Refused:
                    pass  # its rows say "no fixture"
            env["ignore"] = _rest(env)
            env["base"] = _baseline(env)
            done = _run_batches(env, out, batches, save)
            for row in [] if out["stopped"] else [r for r in rows if r["name"] not in done]:
                try:
                    res = one(env, row)
                except PutBackFailed as e:
                    res, out["stopped"] = {"name": row["name"], "result": "broken", "note": str(e), "sent": [],
                                           "changed": [], "secs": 0}, str(e)
                except CutOff:
                    note, out["stopped"] = _recover(env)
                    res = {"name": row["name"], "result": "broken", "note": note, "sent": [], "changed": [], "secs": 0}
                out["rows"].append(fixtures.scrub(res))
                save()
                if out["stopped"]:
                    break
            out["finished"] = not out["stopped"]
    finally:
        try:
            push.off(t)
            out["left"] = heal.disarm(t)
        except RuntimeError as e:
            out["left"] = [str(e)]
        out["cleaned"] = fixtures.clean(ctl, conf)
        _finish(conf, out)
        out["pass"] = out["pass"] and not out["left"]
        results.save(conf, "table", out)
        stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M")
        results.save(conf, f"table-{results.commit(REPO)}-{stamp}", out)
        with open(os.path.join(conf["results_dir"], "table.md"), "w") as f:
            f.write(report.markdown(dict(out, commit=results.commit(REPO),
                                         date=datetime.datetime.now().isoformat(timespec="seconds"))))
    return out
