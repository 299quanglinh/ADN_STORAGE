"""Kiểm thử các ranh giới mới giữa giao diện và lõi mô phỏng."""
from __future__ import annotations
import io
import threading
import unittest
from unittest.mock import patch

from PIL import Image
from engine import CORE_ROOT, MODES, Experiment, Settings, csv_bytes

def png_bytes():
    output=io.BytesIO()
    Image.new("RGB",(3,2),(12,140,210)).save(output,format="PNG")
    return output.getvalue()

def pdf_bytes():
    return (
        b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n"
        b"1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n"
        b"2 0 obj\n<< /Type /Pages /Kids [] /Count 0 >>\nendobj\n"
        b"trailer\n<< /Root 1 0 R >>\n%%EOF\n"
    )

class ExperimentTests(unittest.TestCase):
    def execute(self,data,settings,filename="sample.txt"):
        task=Experiment(data,filename,settings)
        task.start()
        self.assertTrue(task._done.wait(20),"Lượt thử hết thời gian chờ.")
        snapshot=task.snapshot()
        self.assertEqual(snapshot["status"],"complete",snapshot["error"])
        return task,snapshot

    def test_three_file_types_roundtrip_through_all_modes(self):
        for name,data in [
            ("tieng_viet.txt","Đại học Bách khoa Hà Nội\n".encode("utf-8")),
            ("anh.png",png_bytes()),("tai_lieu.pdf",pdf_bytes()),
        ]:
            with self.subTest(filename=name):
                task,snapshot=self.execute(data,Settings(dropout_rate=0,substitution_rate=0),name)
                self.assertEqual(len(snapshot["artifacts"]),4)
                for artifact in snapshot["artifacts"].values():
                    self.assertEqual(artifact["data"],data)
                self.assertTrue(all(row["success"] and row["sha256_match"] for row in snapshot["rows"]))
                self.assertTrue(all(set(row["backends"].values())=={"real"} for row in snapshot["rows"]))
                self.assertEqual(task.data,data)

    def test_one_missing_data_is_recovered_only_with_parity(self):
        settings=Settings(chunk_size=6,dropout_rate=0,substitution_rate=0,force_drop=(("DATA",1),))
        _,snapshot=self.execute(b"DAI HOC BACH KHOA HA NOI",settings)
        self.assertEqual([r["success"] for r in snapshot["rows"]],[False,True,False,True])

    def test_two_missing_data_in_one_group_fail(self):
        settings=Settings(chunk_size=6,dropout_rate=0,substitution_rate=0,
                          force_drop=(("DATA",0),("DATA",1)))
        _,snapshot=self.execute(b"DAI HOC BACH KHOA HA NOI",settings)
        self.assertTrue(all(not row["success"] for row in snapshot["rows"]))
        self.assertEqual(snapshot["artifacts"],{})

    def test_arbitrary_binary_bytes_are_preserved(self):
        data=bytes(range(256))*2
        _,snapshot=self.execute(data,Settings(dropout_rate=0,substitution_rate=0),"all_bytes.png")
        self.assertEqual(snapshot["artifacts"]["HYBRID"]["data"],data)

    def test_seed_sequence_is_shared_and_repeatable(self):
        settings=Settings(trials=3,seed=42,dropout_rate=0.1,substitution_rate=0.005)
        _,first=self.execute(b"DAI HOC BACH KHOA HA NOI"*5,settings)
        _,second=self.execute(b"DAI HOC BACH KHOA HA NOI"*5,settings)
        for mode in MODES:
            self.assertEqual([r["seed"] for r in first["rows"] if r["ecc_mode"]==mode],[42,43,44])
        def stable(rows):
            return [{key:value for key,value in row.items() if key!="elapsed_ms"} for row in rows]
        self.assertEqual(stable(first["rows"]),stable(second["rows"]))

    def test_original_report_counts_are_reproduced(self):
        data=(CORE_ROOT/"data/samples/sample_medium.txt").read_bytes()
        settings=Settings(seed=10300,trials=30,dropout_rate=0.15,substitution_rate=0)
        _,snapshot=self.execute(data,settings)
        self.assertEqual([r["success_count"] for r in snapshot["summary"]],[0,10,27,30])
        self.assertEqual([r["trials"] for r in snapshot["summary"]],[30]*4)

    def test_cancelled_benchmark_uses_actual_completed_denominators(self):
        import engine
        original=engine.run_simulation
        entered=threading.Event()
        proceed=threading.Event()
        def paused(*args,**kwargs):
            entered.set()
            if not proceed.wait(5):
                raise RuntimeError("Chưa nhận tín hiệu tiếp tục kiểm thử.")
            return original(*args,**kwargs)
        with patch("engine.run_simulation",side_effect=paused):
            task=Experiment(b"ABC", "a.txt", Settings(trials=20,dropout_rate=0,substitution_rate=0))
            task.start()
            self.assertTrue(entered.wait(5))
            task.cancel()
            proceed.set()
            self.assertTrue(task._done.wait(10))
        snapshot=task.snapshot()
        self.assertEqual(snapshot["status"],"cancelled")
        self.assertEqual(snapshot["completed"],1)
        self.assertEqual(snapshot["summary"][0]["trials"],1)
        self.assertEqual(snapshot["summary"][0]["recovery_rate_pct"],100)

    def test_empty_input_and_impossible_forced_drop_are_rejected(self):
        with self.assertRaises(ValueError):
            Experiment(b"","empty.txt",Settings())
        with self.assertRaises(ValueError):
            Experiment(b"A","one.txt",Settings(force_drop=(("DATA",1),)))
        with self.assertRaises(ValueError):
            Experiment(b"AB","two.txt",Settings(chunk_size=1,group_size=1,force_drop=(("DATA",0),("DATA",1))))
        with self.assertRaises(ValueError):
            Experiment(b"AB","two.txt",Settings(modes=()))

    def test_csv_keeps_utf8_and_structured_fields(self):
        _,snapshot=self.execute("Hà Nội".encode(),Settings(dropout_rate=0,substitution_rate=0),"tiếng Việt.txt")
        exported=csv_bytes(snapshot["rows"]).decode("utf-8-sig")
        self.assertIn("tiếng Việt.txt",exported)
        self.assertIn("original_sha256",exported)
        self.assertIn("force_drop",exported)

if __name__=="__main__":
    unittest.main()
