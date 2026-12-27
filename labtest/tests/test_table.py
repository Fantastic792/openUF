import json
import os
import shutil
import tempfile
import unittest
from unittest import mock

from labtest import table, unifi

BOOL = {"kind": "bool", "values": [True, False]}
GUARD_ONE = '\t\tiifname "phy0-ap0" ether daddr 01:80:c2:00:00:00 drop'  # nft -s list ruleset, as seen on vm1
GUARD_ALL = '\t\tiifname { "phy0-ap0", "phy1-ap0" } ether daddr 01:80:c2:00:00:00 drop'


def row(key="hide_ssid", risk="safe", obj="WlanConf", field=BOOL, keys=None):
    return {"name": f"{obj}.{key}", "obj": obj, "key": key, "field": field, "risk": risk, "needs": "vm", "set": None,
            "keys": keys if keys is not None else [key]}


class Router:
    """Fake target plus router state. What a put does is set by the flags."""

    def __init__(self, kind="vm"):
        self.name, self.host, self.kind = "fake", "h", kind
        self.up, self.come_back, self.running = True, True, True
        self.lines, self.pushes, self.applied, self.pid, self.errors = ["base=1"], [], None, "100", []
        self.sends = self.applies = True
        self.changes = self.sticks = self.restarts = self.logs_error = self.cuts = False
        self.cmds, self.lag, self.late, self.newkey = [], 0, None, []
        self.nft, self.guard = [GUARD_ONE], None  # guard "flip" / "back": the l2guard rule regroups then (F2)

    # target side
    def ssh(self, cmd, timeout=20, stdin=None):
        self.cmds.append(cmd)
        if not self.up:
            return 255, ""
        if "openuf running" in cmd:
            return (0 if self.running else 1), ""
        return 0, ""

    def reachable(self):
        return self.up

    def wait(self, up, secs):
        self.up = self.come_back
        return self.come_back

    def snap(self):
        if not self.up:
            raise RuntimeError("not reachable")
        if self.late is not None:  # the put-back reaches the snapshot only after `lag` more takes
            self.late[0] -= 1
            if self.late[0] < 0:
                self.lines, self.late = self.late[1], None
        return {"uci": list(self.lines), "nft": list(self.nft)}

    # what the router does with a push carrying the controller's object
    def react(self, obj, is_flip):
        if not self.sends:
            return
        cv = str(len(self.pushes) + 1)
        self.pushes.append({"cfgversion": cv, "keys": {f"w.{k}": str(v) for k, v in obj.items() if k != "_id"}})
        if self.cuts and is_flip:
            self.up = False
            return
        if self.applies or not is_flip:
            self.applied = cv
        if self.guard:
            self.nft = [GUARD_ALL if (self.guard == "flip") == is_flip else GUARD_ONE]
        if self.changes and not (self.sticks and not is_flip):
            lines = ["base=1"] + [f"w.{k}={v}" for k, v in sorted(obj.items()) if k not in ("_id", "name", "uapsd_enabled")
                                  and v is True]
            if self.newkey and not is_flip:  # the controller made a new roaming key on the put-back
                lines += [f"w.r1kh=<{cv}>"] + self.newkey
            if self.lag and not is_flip:
                self.late = [self.lag, lines]
            else:
                self.lines = lines
        if is_flip and self.restarts:
            self.pid = "101"
        if is_flip and self.logs_error:
            self.errors = ["lua: inform.lua:12: attempt to index a nil value"]


class Ctl:
    def __init__(self, router, obj=None):
        self.r = router
        self.obj = obj if obj is not None else {"_id": "w1", "name": "T", "hide_ssid": False}
        self.puts, self.refuse, self.refuse_putback, self.flips = [], False, False, 0
        self.side, self.sticky = {}, False  # side: keys the controller changes itself on a flip; sticky: they stay

    def login(self):
        pass

    def get(self, path):  # ring-2 lists (fixtures.clean)
        return [dict(x) for x in getattr(self, "items", {}).get(path, [])]

    def delete(self, path):
        self.deletes = getattr(self, "deletes", []) + [path]

    def locate(self, obj, host, wlan):
        return ("rest/wlanconf/w1", dict(self.obj)) if obj == "WlanConf" and wlan == "T" else None

    def devices(self):  # devs: APs whose radio_table each put rewrites, as iot_channel_lock does (rewrite=False: not)
        return [dict(d) for d in getattr(self, "devs", [])]

    def put(self, path, body):
        if path.startswith("rest/device/"):
            self.dev_puts = getattr(self, "dev_puts", []) + [(path, body)]
            next(d for d in self.devs if path.endswith(d["_id"])).update(body)
            return
        self.puts.append((path, dict(body)))
        if self.refuse:
            raise unifi.Refused(f"controller refused {path}: api.err.Invalid")
        is_flip = "uapsd_enabled" not in body and (len([p for p in self.puts if "uapsd_enabled" not in p[1]]) % 2 == 1)
        if self.refuse_putback and "uapsd_enabled" not in body and not is_flip:
            raise RuntimeError("controller: HTTP 500 on " + path)
        self.obj.update(body)
        if is_flip or self.sticky:
            self.obj.update(self.side)
        for d in [d for d in getattr(self, "devs", []) if "radio_table" in d] if getattr(self, "rewrite", True) else []:
            d["radio_table"] = [dict(x, channel=6 if is_flip else "auto") for x in d["radio_table"]]
        self.r.react(self.obj, is_flip)

    def force_push(self, wlan_id):
        self.put("rest/wlanconf/w1", {"uapsd_enabled": not self.obj.get("uapsd_enabled", False)})


class TableTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.dir)
        self.conf = {"results_dir": self.dir, "row_wlan": "T"}
        self.r = Router()
        self.ctl = Ctl(self.r)
        for target, new in (("time.sleep", None), ("labtest.table.snapshot.take", lambda t: t.snap()),
                            ("labtest.table.push.pushes", lambda t: list(t.pushes)),
                            ("labtest.table._applied", lambda t: t.applied), ("labtest.table._pid", lambda t: t.pid),
                            ("labtest.table._errors", lambda t, mark: t.errors)):
            p = mock.patch(target, new) if new else mock.patch(target)
            p.start()
            self.addCleanup(p.stop)
        self.ctl.force_push("w1")  # the router has seen one push before any row

    def env(self):
        return {"conf": self.conf, "t": self.r, "ctl": self.ctl, "wlan": "T", "ignore": frozenset(),
                "base": self.r.pushes[-1], "push_wait": 10, "apply_wait": 10}

    def flips(self):
        return [b for _, b in self.ctl.puts if "uapsd_enabled" not in b]

    def journal(self):
        return os.path.join(self.dir, "table-pending.json")

    # one row, step by step
    def test_skip_risk_is_not_covered_with_the_reason(self):
        res = table.one(self.env(), row(risk="skip: secret"))
        self.assertEqual((res["result"], res["note"]), ("not_covered", "secret"))
        self.assertEqual(self.flips(), [])

    def test_no_such_object_is_not_covered(self):
        res = table.one(self.env(), row(obj="Setting.ntp", key="x"))
        self.assertEqual((res["result"], res["note"]), ("not_covered", "the site has no such object"))

    def test_flip_none_is_not_covered(self):
        res = table.one(self.env(), row(key="pmf_mode", field={"kind": "enum", "values": ["disabled", "required"]}))
        self.assertEqual((res["result"], res["note"]), ("not_covered", "not set on this object"))
        self.assertEqual(self.flips(), [])

    def test_refused_put_is_not_covered_and_nothing_is_left(self):
        self.ctl.refuse = True
        res = table.one(self.env(), row())
        self.assertEqual(res["result"], "not_covered")
        self.assertIn("controller refused", res["note"])
        self.assertEqual(len(self.flips()), 1)  # no put-back of a put that never happened
        self.assertFalse(os.path.exists(self.journal()))

    def test_no_push_is_not_sent(self):
        self.r.sends = False
        res = table.one(self.env(), row())
        self.assertEqual(res["result"], "not_sent")
        self.assertEqual(self.flips(), [{"hide_ssid": True}, {"hide_ssid": False}])
        self.assertFalse(os.path.exists(self.journal()))

    def test_push_not_applied_is_broken(self):
        self.r.applies = False
        res = table.one(self.env(), row())
        self.assertEqual(res["result"], "broken")
        self.assertIn("not applied", res["note"])
        self.assertEqual(self.flips()[-1], {"hide_ssid": False})

    def test_push_but_no_router_change_is_ignored(self):
        res = table.one(self.env(), row())
        self.assertEqual(res["result"], "ignored")
        self.assertEqual(res["sent"], ["-w.hide_ssid=False", "+w.hide_ssid=True"])
        self.assertEqual(res["changed"], [])

    def test_router_change_without_check_is_not_covered(self):
        self.r.changes = True
        res = table.one(self.env(), row())
        self.assertEqual((res["result"], res["note"]), ("not_covered", "router changed, no check yet"))
        self.assertEqual(res["changed"], ["uci: +w.hide_ssid=True"])
        self.assertEqual(res["also_changed"], [])
        self.assertEqual(self.ctl.obj["hide_ssid"], False)

    def test_check_result_decides_works_or_broken(self):
        self.r.changes = True
        seen = []
        with mock.patch("labtest.table.snapshot.bss", lambda snap, ssid: (seen.append(ssid), [["x"]])[1]):
            ok = dict(row(), check=lambda blocks, new: (blocks == [["x"]] and new == {"hide_ssid": True}, ""))
            self.assertEqual(table.one(self.env(), ok)["result"], "works")
            bad = dict(row(), check=lambda blocks, new: (False, "ignore_broadcast_ssid=0"))
            res = table.one(self.env(), bad)
        self.assertEqual((res["result"], res["note"]), ("broken", "check failed: ignore_broadcast_ssid=0"))
        self.assertEqual(seen, ["T", "T"])

    def test_snapshot_waits_until_the_router_is_quiet(self):
        snaps = [{"uci": ["a"]}, {"uci": ["b"]}, {"uci": ["c"]}, {"uci": ["c"]}, {"uci": ["d"]}]
        with mock.patch("labtest.table.snapshot.take", side_effect=snaps):
            self.assertEqual(table._snap(self.env()), {"uci": ["c"]})

    def test_router_that_goes_back_late_is_not_broken(self):
        # openUF's l2guard rebuilds once a minute: the router is back, only later than the apply
        self.r.changes, self.r.lag = True, 8
        res = table.one(self.env(), row())
        self.assertEqual(res["result"], "not_covered")
        self.assertNotIn("did not go back", res["note"])

    def test_only_new_roaming_keys_after_put_back_is_known_f4(self):
        self.r.changes, self.r.newkey = True, ["w.r0kh=<n>"]
        res = table.one(self.env(), row())
        self.assertEqual(res["result"], "not_covered")  # judged from the flip, not "did not go back"
        self.assertIn("known: F4 (controller made a new roaming key)", res["note"])
        self.assertNotIn("did not go back", res["note"])

    def test_roaming_keys_plus_another_difference_is_still_broken(self):
        self.r.changes, self.r.newkey = True, ["w.r0kh=<n>", "w.other=1"]
        res = table.one(self.env(), row())
        self.assertEqual(res["result"], "broken")
        self.assertIn("did not go back", res["note"])

    def test_only_l2guard_after_put_back_is_known_f2(self):
        self.r.changes, self.r.guard = True, "back"
        res = table.one(self.env(), row())
        self.assertEqual(res["result"], "not_covered")  # the flip's own result stays
        self.assertIn("known: F2 (l2guard rebuilt late)", res["note"])
        self.assertNotIn("did not go back", res["note"])

    def test_l2guard_plus_another_difference_after_put_back_is_still_broken(self):
        self.r.changes, self.r.guard, self.r.sticks = True, "back", True
        res = table.one(self.env(), row())
        self.assertEqual(res["result"], "broken")
        self.assertIn("did not go back", res["note"])
        # table.json keeps every line (the note is cut to 3), so the one that is not l2guard can be seen
        self.assertTrue(any("01:80:c2" not in x for x in res["back"]), res["back"])
        self.assertTrue(any("01:80:c2" in x for x in res["back"]), res["back"])

    def test_l2guard_set_form_is_known_f2(self):
        lines = ['nft: -\t\tiifname "phy0-ap0" ether daddr 01:80:c2:00:00:00 drop',
                 'nft: +\t\tiifname { "phy0-ap0", "phy1-ap0" } ether daddr 01:80:c2:00:00:00 drop',
                 'nft: +\t\toifname { "phy0-ap0", "phy1-ap0" } ether daddr 01:80:c2:00:00:00 drop']
        self.assertEqual(table._known(lines), ["known: F2 (l2guard rebuilt late)"])
        self.assertIsNone(table._known(lines + ["uci: +wireless.x.y='1'"]))
        # release-run6 noise rerun: Device.locked sent nothing, its baseline caught the VLAN-tag rule mid-rebuild
        vlan = ['nft: -\t\tiifname "phy0-ap0" ether type 8021q drop',
                'nft: +\t\tiifname { "phy0-ap0", "phy1-ap0" } ether type 8021q drop']
        self.assertEqual(table._known(lines + vlan), ["known: F2 (l2guard rebuilt late)"])

    def test_flip_that_only_moves_l2guard_is_ignored_known_f2(self):
        self.r.guard = "flip"
        res = table.one(self.env(), row())
        self.assertEqual((res["result"], res["note"]), ("ignored", "known: F2 (l2guard rebuilt late)"))

    def test_flip_with_l2guard_and_a_real_change_is_judged_as_before(self):
        self.r.changes, self.r.guard = True, "flip"
        res = table.one(self.env(), row())
        self.assertEqual((res["result"], res["note"]), ("not_covered", "router changed, no check yet"))

    def test_router_that_does_not_go_back_is_broken(self):
        self.r.changes = self.r.sticks = True
        res = table.one(self.env(), row())
        self.assertEqual(res["result"], "broken")
        self.assertIn("did not go back", res["note"])

    def test_lua_error_in_log_is_broken(self):
        self.r.logs_error = True
        res = table.one(self.env(), row())
        self.assertEqual(res["result"], "broken")
        self.assertIn("attempt to index", res["note"])

    def test_openuf_restart_is_broken(self):
        self.r.restarts = True
        res = table.one(self.env(), row())
        self.assertEqual(res["result"], "broken")
        self.assertIn("pid", res["note"])

    def test_absent_bool_goes_back_as_false(self):
        self.ctl.obj = {"_id": "w1", "name": "T"}
        table.one(self.env(), row(key="l2_isolation"))
        self.assertEqual(self.flips(), [{"l2_isolation": True}, {"l2_isolation": False}])

    def test_what_the_controller_changed_on_its_own_is_put_back_too(self):
        self.ctl.obj.update(wlan_band="both", x_passphrase="hunter2hunter2")
        self.ctl.side = {"wlan_band": "2g"}  # e.g. enhanced_iot: the controller narrows the band itself
        res = table.one(self.env(), row(keys=["hide_ssid", "wlan_band", "x_passphrase", "name"]))
        self.assertEqual(res["also_changed"], ["wlan_band"])  # so a router change is not credited to hide_ssid alone
        self.assertEqual(self.ctl.obj["wlan_band"], "both")
        self.assertEqual(self.flips()[-1], {"hide_ssid": False, "wlan_band": "both", "name": "T"})
        self.assertNotIn("hunter2", str(self.ctl.puts))

    def test_radio_tables_the_controller_rewrote_are_put_back(self):
        # iot_channel_lock: the flip sets 2.4 GHz to 6 on every AP, the put-back to Auto, not to 11 (lab 2026-11-28)
        self.ctl.devs = [{"_id": "d1", "radio_table": [{"radio": "ng", "channel": 11}]},
                         {"_id": "d2", "radio_table": [{"radio": "ng", "channel": 6}]}]
        res = table.one(self.env(), row())
        self.assertEqual([d["radio_table"][0]["channel"] for d in self.ctl.devs], [11, 6])
        self.assertIn("Device.radio_table", res["also_changed"])

    def test_a_pending_device_without_an_id_does_not_stop_the_put_back(self):
        # stat/device lists an AP waiting for adoption with no _id and no radio_table (vm4, lab 2026-11-29):
        # the radio put-back crashed on it with KeyError '_id' and stopped the whole release run
        self.ctl.devs = [{"_id": "d1", "radio_table": [{"radio": "ng", "channel": 11}]},
                         {"state": 2, "adopted": False}]
        res = table.one(self.env(), row())
        self.assertEqual(self.ctl.devs[0]["radio_table"][0]["channel"], 11)
        self.assertIn("Device.radio_table", res["also_changed"])

    def test_a_radio_table_rewritten_late_is_put_back_too(self):
        self.ctl.devs = [{"_id": "d1", "radio_table": [{"radio": "ng", "channel": 6}]}]
        self.ctl.rewrite, seen = False, []

        def late():  # the controller reaches this AP only after the first look
            seen.append(1)
            if len(seen) == 3:
                self.ctl.devs[0]["radio_table"] = [{"radio": "ng", "channel": "auto"}]
            return [dict(d) for d in self.ctl.devs]
        with mock.patch.object(self.ctl, "devices", side_effect=late):
            table.one(self.env(), row())
        self.assertEqual(len(getattr(self.ctl, "dev_puts", [])), 1)  # put back after the push, not before
        self.assertEqual(self.ctl.devs[0]["radio_table"][0]["channel"], 6)

    def test_untouched_radio_tables_are_not_put(self):
        self.ctl.devs = [{"_id": "d1", "radio_table": [{"radio": "ng", "channel": 11}]}]
        with mock.patch.object(self.ctl, "devices", return_value=[{"_id": "d1", "radio_table": [{"radio": "ng", "channel": 11}]}]):
            res = table.one(self.env(), row())
        self.assertEqual(getattr(self.ctl, "dev_puts", []), [])
        self.assertNotIn("Device.radio_table", res["also_changed"])

    def test_a_key_that_does_not_come_back_stops_the_row_loudly(self):
        self.ctl.obj["wlan_band"] = "both"
        self.ctl.side, self.ctl.sticky = {"wlan_band": "2g"}, True
        with self.assertRaises(table.PutBackFailed):
            table.one(self.env(), row(keys=["hide_ssid", "wlan_band"]))
        self.assertTrue(os.path.exists(self.journal()))

    def test_journal_holds_the_old_value_during_the_row(self):
        seen = []
        real = self.ctl.put
        self.ctl.put = lambda path, body: (seen.append(json.load(open(self.journal()))), real(path, body))
        table.one(self.env(), row())
        self.assertEqual(seen[0], {"path": "rest/wlanconf/w1", "old": {"hide_ssid": False}})  # keys: ["hide_ssid"]
        self.assertFalse(os.path.exists(self.journal()))

    # the whole run
    def run_table(self, rowlist, kind="vm"):
        self.r.kind = kind
        with mock.patch("labtest.table.push.on"), mock.patch("labtest.table.push.off"), \
                mock.patch("labtest.table.heal") as heal, mock.patch("labtest.table.proof._openuf_back"), \
                mock.patch("labtest.table.plug._connected", return_value=True), \
                mock.patch("labtest.table.results.save") as save, \
                mock.patch("labtest.table.results.commit", return_value="abc1234"):
            heal.disarm.return_value = []
            heal.healed.return_value = True
            out = table.run(self.conf, self.r, self.ctl, rowlist)
        return out, save, heal

    def test_no_row_port_is_skip(self):
        r = table.one(self.env(), row(obj="Device.port_overrides", key="isolation", risk="cutoff"))
        self.assertEqual(r["result"], "not_covered")
        self.assertIn("no row_port", r["note"])
        self.assertEqual(self.flips(), [])

    def test_clean_at_start_removes_dead_run_leftovers(self):
        with open(os.path.join(self.dir, "table-ties.json"), "w") as f:
            json.dump([{"path": "rest/wlanconf/w1", "old": {"usergroup_id": "g0"}}], f)
        self.ctl.items = {"rest/usergroup": [{"_id": "g9", "name": "labtest-fixture"}]}
        self.run_table([])
        untie = self.ctl.puts.index(("rest/wlanconf/w1", {"usergroup_id": "g0"}))
        self.assertGreaterEqual(untie, 0)
        self.assertIn("rest/usergroup/g9", self.ctl.deletes)
        self.assertFalse(os.path.exists(os.path.join(self.dir, "table-ties.json")))

    def test_pending_row_is_put_back_at_start(self):
        with open(self.journal(), "w") as fh:
            json.dump({"path": "rest/wlanconf/w1", "old": {"hide_ssid": True}}, fh)
        self.ctl.obj["hide_ssid"] = False
        self.ctl.puts.clear()
        self.run_table([])
        self.assertEqual(self.ctl.puts[0], ("rest/wlanconf/w1", {"hide_ssid": True}))
        self.assertFalse(os.path.exists(self.journal()))

    def test_pending_row_on_a_deleted_object_is_dropped(self):
        with open(self.journal(), "w") as fh:
            json.dump({"path": "rest/hotspot2conf/gone", "old": {"name": "x"}}, fh)
        put = self.ctl.put
        def gone(path, body):
            if path == "rest/hotspot2conf/gone":
                raise unifi.Refused("controller refused " + path + ": api.err.IdInvalid")
            return put(path, body)
        self.ctl.put = gone
        self.run_table([])
        self.assertFalse(os.path.exists(self.journal()))

    def test_failed_put_back_stops_the_run(self):
        self.ctl.refuse_putback = True
        out, _, _ = self.run_table([row(), row(key="l2_isolation")])
        self.assertFalse(out["pass"])
        self.assertEqual([x["name"] for x in out["rows"]], ["WlanConf.hide_ssid"])
        self.assertEqual(out["rows"][0]["result"], "broken")
        self.assertIn("put-back", out["stopped"])
        self.assertTrue(os.path.exists(self.journal()))

    def test_cut_off_row_on_a_vm_is_broken_and_the_run_goes_on(self):
        self.r.cuts = True
        out, _, heal = self.run_table([row(), row(key="l2_isolation", risk="skip: secret")])
        self.assertEqual(out["rows"][0]["result"], "broken")
        self.assertEqual(out["rows"][0]["note"], "cut off, healed by the timer")
        self.assertEqual(len(out["rows"]), 2)
        self.assertIsNone(out["stopped"])
        self.assertEqual(self.ctl.obj["hide_ssid"], False)  # put back
        self.assertGreaterEqual(heal.arm.call_count, 2)  # armed again after the heal

    def test_cut_off_row_on_hardware_stops_the_run(self):
        self.r.cuts = True
        out, _, _ = self.run_table([row(), row(key="l2_isolation", risk="skip: secret")], kind="hw")
        self.assertFalse(out["pass"])
        self.assertEqual(len(out["rows"]), 1)
        self.assertIn("hardware", out["stopped"])

    def test_cut_off_that_does_not_come_back_stops_the_run(self):
        self.r.cuts, self.r.come_back = True, False
        out, _, _ = self.run_table([row(), row(key="l2_isolation", risk="skip: secret")])
        self.assertEqual(out["rows"][0]["note"], "cut off, did not come back")
        self.assertEqual(len(out["rows"]), 1)

    def test_results_are_saved_after_every_row(self):
        out, save, heal = self.run_table([row(), row(key="a", risk="skip: secret"), row(key="b", risk="skip: secret")])
        names = [c[0][1] for c in save.call_args_list]
        self.assertGreaterEqual(names.count("table"), 3)
        self.assertIn("table-abc1234-", names[-1])
        self.assertTrue(out["pass"])
        self.assertEqual(out["counts"]["ignored"], 1)
        self.assertEqual(out["counts"]["not_covered"], 2)
        self.assertTrue(os.path.exists(os.path.join(self.dir, "table.md")))
        heal.disarm.assert_called()

    # rows that sent nothing in the last run, flipped together
    def quiet_before(self, *names, finished=True):
        with open(os.path.join(self.dir, "table-abc-20261201-0100.json"), "w") as f:
            json.dump({"finished": finished, "rows": [{"name": n, "result": "not_sent"} for n in names]}, f)

    def two(self):
        self.ctl.obj["l2_isolation"] = False
        return [row(keys=["hide_ssid", "l2_isolation"]), row(key="l2_isolation", keys=["hide_ssid", "l2_isolation"])]

    def test_rows_that_sent_nothing_last_time_share_one_wait(self):
        self.r.sends = False
        self.quiet_before("WlanConf.hide_ssid", "WlanConf.l2_isolation")
        with mock.patch("labtest.table._baseline", return_value=self.r.pushes[-1]), \
                mock.patch("labtest.table._new_push", return_value=None) as wait:
            out, _, _ = self.run_table(self.two())
        self.assertEqual({x["name"]: x["result"] for x in out["rows"]},
                         {"WlanConf.hide_ssid": "not_sent", "WlanConf.l2_isolation": "not_sent"})
        self.assertEqual(wait.call_count, 1)
        # each one flipped, then the values from before the first flip go back in one put
        self.assertEqual(self.flips(), [{"hide_ssid": True}, {"l2_isolation": True},
                                        {"hide_ssid": False, "l2_isolation": False}])
        self.assertFalse(os.path.exists(self.journal()))
        self.assertTrue(out["pass"])

    def test_a_batch_that_sends_something_runs_again_row_by_row(self):
        self.quiet_before("WlanConf.hide_ssid", "WlanConf.l2_isolation")
        with mock.patch("labtest.table._baseline", side_effect=lambda env: self.r.pushes[-1]), \
                mock.patch("labtest.table.one", side_effect=lambda env, r: dict(table._result(r), result="ignored")) as one:
            out, _, _ = self.run_table(self.two())
        self.assertEqual([c.args[1]["name"] for c in one.call_args_list],
                         ["WlanConf.hide_ssid", "WlanConf.l2_isolation"])
        self.assertEqual([x["result"] for x in out["rows"]], ["ignored", "ignored"])
        self.assertEqual((self.ctl.obj["hide_ssid"], self.ctl.obj["l2_isolation"]), (False, False))

    def test_pushes_from_before_the_batch_do_not_count(self):
        # the lab, 2026-12-27: the baseline's own flip was among the last five pushes, so every batch ran again
        self.ctl.force_push("w1")
        self.ctl.force_push("w1")
        self.r.sends = False
        res, why = table._batch(self.env(), self.two())
        self.assertEqual(([x["result"] for x in res], why), (["not_sent", "not_sent"], ""))

    def test_only_the_half_that_sends_runs_row_by_row(self):
        rows = [dict(row(), name=f"WlanConf.k{i}") for i in range(8)]
        self.quiet_before(*[r["name"] for r in rows])
        asked = []

        def batch(env, b):
            asked.append(len(b))
            if any(r["name"] == "WlanConf.k5" for r in b):
                return None, "sent: led"
            return [dict(table._result(r), result="not_sent") for r in b], ""
        with mock.patch("labtest.table._batch", side_effect=batch), \
                mock.patch("labtest.table.one", side_effect=lambda env, r: dict(table._result(r), result="ignored")) as one:
            out, _, _ = self.run_table(rows)
        self.assertEqual([c.args[1]["name"] for c in one.call_args_list],
                         ["WlanConf.k4", "WlanConf.k5"])
        self.assertEqual(asked, [8, 4, 4, 2, 2])  # a pair that sends goes straight to single rows
        self.assertEqual((out["counts"]["not_sent"], out["counts"]["ignored"]), (6, 2))
        self.assertEqual(out["reruns"][0]["why"], "sent: led")

    def test_a_push_that_comes_after_the_wait_is_not_missed(self):
        self.quiet_before("WlanConf.hide_ssid", "WlanConf.l2_isolation")
        with mock.patch("labtest.table._baseline", side_effect=lambda env: self.r.pushes[0]), \
                mock.patch("labtest.table._new_push", return_value=None):
            res, why = table._batch(dict(self.env(), base=self.r.pushes[0]), self.two())
        self.assertIsNone(res)
        self.assertIn("hide_ssid", why)

    def test_a_router_change_without_a_push_is_not_missed(self):
        self.r.sends = False
        real = self.ctl.put
        self.ctl.put = lambda path, body: (real(path, body), self.r.lines.append("odd=1"))
        with mock.patch("labtest.table._baseline", side_effect=lambda env: self.r.pushes[-1]):
            with self.assertRaises(table.PutBackFailed):  # it never goes back: no row may start from there
                table._batch(self.env(), self.two())

    def test_a_refused_row_in_a_batch_is_not_covered(self):
        self.r.sends, real = False, self.ctl.put

        def put(path, body):
            if body == {"l2_isolation": True}:
                raise unifi.Refused("controller refused x")
            real(path, body)
        self.ctl.put = put
        res, _ = table._batch(self.env(), self.two())
        self.assertEqual([(x["result"], x["note"]) for x in res],
                         [("not_sent", ""), ("not_covered", "controller refused x")])

    def test_a_cut_off_batch_runs_again_row_by_row(self):
        self.quiet_before("WlanConf.hide_ssid", "WlanConf.l2_isolation")
        with mock.patch("labtest.table._batch", side_effect=table.CutOff), \
                mock.patch("labtest.table._recover", return_value=("healed", None)), \
                mock.patch("labtest.table.one", side_effect=lambda env, r: dict(table._result(r), result="ignored")) as one:
            out, _, _ = self.run_table(self.two())
        self.assertEqual(one.call_count, 2)
        self.assertTrue(out["finished"])

    def test_a_failed_batch_put_back_stops_the_run_and_keeps_the_journal(self):
        self.r.sends, real = False, self.ctl.put

        def put(path, body):
            if len(body) == 2:
                raise RuntimeError("controller: HTTP 500")
            real(path, body)
        self.ctl.put = put
        self.quiet_before("WlanConf.hide_ssid", "WlanConf.l2_isolation")
        with mock.patch("labtest.table._baseline", return_value=self.r.pushes[-1]):
            out, _, _ = self.run_table(self.two() + [row(key="other")])
        self.assertIn("put-back", out["stopped"])
        self.assertFalse(out["finished"] or out["pass"])
        with open(self.journal()) as f:
            self.assertEqual(json.load(f)["batch"],
                             [{"path": "rest/wlanconf/w1", "old": {"hide_ssid": False, "l2_isolation": False}}])

    def test_a_pending_batch_is_put_back_at_start(self):
        with open(self.journal(), "w") as fh:
            json.dump({"batch": [{"path": "rest/wlanconf/w1", "old": {"hide_ssid": True}},
                                 {"path": "rest/wlanconf/w1", "old": {"l2_isolation": True}}]}, fh)
        self.ctl.puts.clear()
        self.run_table([])
        self.assertEqual([b for _, b in self.ctl.puts[:2]], [{"hide_ssid": True}, {"l2_isolation": True}])
        self.assertFalse(os.path.exists(self.journal()))

    def test_no_batch_and_an_unfinished_run_keep_row_by_row(self):
        self.quiet_before("WlanConf.hide_ssid", "WlanConf.l2_isolation")
        self.assertEqual(table._batches(self.conf, self.two(), False), [])
        self.assertEqual([len(b) for b in table._batches(self.conf, self.two(), True)], [2])
        self.quiet_before("WlanConf.hide_ssid", "WlanConf.l2_isolation", finished=False)
        self.assertEqual(table._batches(self.conf, self.two(), True), [])

    def test_broken_row_fails_the_run(self):
        self.r.logs_error = True
        out, _, _ = self.run_table([row()])
        self.assertFalse(out["pass"])


if __name__ == "__main__":
    unittest.main()


class BaselineRetry(unittest.TestCase):
    """A target that just rebooted misses the first push: table waits for it and pushes again."""

    def env(self):
        ctl = mock.Mock()
        ctl.locate.return_value = ("p", {"_id": "w"})
        return {"ctl": ctl, "t": mock.Mock(), "wlan": "x"}

    def test_a_missed_push_is_retried_after_the_ap_is_back(self):
        env = self.env()
        got = iter([None, {"cfgversion": "a"}, {"cfgversion": "b"}])
        with mock.patch.object(table.push, "pushes", return_value=[]),                 mock.patch.object(table, "_new_push", side_effect=lambda e, b: next(got)),                 mock.patch.object(table, "_wait_applied"),                 mock.patch.object(table.plug, "_connected") as conn:
            self.assertEqual(table._baseline(env)["cfgversion"], "b")
        self.assertEqual(conn.call_count, 1)
        self.assertEqual(env["ctl"].force_push.call_count, 3)

    def test_no_push_after_every_try_still_stops_the_run(self):
        env = self.env()
        with mock.patch.object(table.push, "pushes", return_value=[]),                 mock.patch.object(table, "_new_push", return_value=None),                 mock.patch.object(table.plug, "_connected"):
            with self.assertRaises(RuntimeError):
                table._baseline(env)
        self.assertEqual(env["ctl"].force_push.call_count, 3)

