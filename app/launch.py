"""Mở lại phiên app đang chạy hoặc khởi động Streamlit từ đúng thư mục."""
from pathlib import Path
import os
import subprocess
import sys
import urllib.request
import webbrowser

ROOT = Path(__file__).resolve().parent
URL = "http://127.0.0.1:8501"
os.chdir(ROOT)
try:
    with urllib.request.urlopen(URL + "/app/static/identity.txt", timeout=1) as response:
        is_our_app = response.read().decode("utf-8").strip() == "dna-storage-thai-trung-linh"
except (OSError, UnicodeError):
    is_our_app = False
if is_our_app:
    webbrowser.open(URL)
else:
    raise SystemExit(subprocess.call([
        sys.executable, "-m", "streamlit", "run", str(ROOT / "app.py"),
        "--server.headless=false",
    ]))
