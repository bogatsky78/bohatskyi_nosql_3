import csv
import re
from pathlib import Path

SRC = Path("data/ml-1m")
DST = Path("import")
DST.mkdir(exist_ok=True)

YEAR_RE = re.compile(r"^(.*)\s+\((\d{4})\)\s*$")


def read_dat(name):
    with open(SRC / name, encoding="latin-1") as f:
        for line in f:
            yield line.rstrip("\n").split("::")


with open(DST / "movies.csv", "w", newline="", encoding="utf-8") as f_out:
    writer = csv.writer(f_out)
    writer.writerow(["movieId", "title", "year", "genres"])
    for movie_id, raw_title, genres in read_dat("movies.dat"):
        m = YEAR_RE.match(raw_title)
        title, year = (m.group(1), m.group(2)) if m else (raw_title, "")
        writer.writerow([movie_id, title, year, genres])

with open(DST / "ratings.csv", "w", newline="", encoding="utf-8") as f_out:
    writer = csv.writer(f_out)
    writer.writerow(["userId", "movieId", "rating", "timestamp"])
    for parts in read_dat("ratings.dat"):
        writer.writerow(parts)

with open(DST / "users.csv", "w", newline="", encoding="utf-8") as f_out:
    writer = csv.writer(f_out)
    writer.writerow(["userId", "gender", "age", "occupation"])
    for parts in read_dat("users.dat"):
        writer.writerow(parts[:4])

for name in ("movies.csv", "users.csv", "ratings.csv"):
    with open(DST / name, encoding="utf-8") as f:
        print(f"{name}: {sum(1 for _ in f) - 1} rows")
