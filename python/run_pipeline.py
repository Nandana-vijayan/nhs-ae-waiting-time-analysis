"""
run_pipeline.py: rebuild the whole project from the raw CSV in one command.

    python python/run_pipeline.py            # build database + export tables
    python python/run_pipeline.py --show     # also print every query result

Steps
  1. Create a fresh SQLite database (nhs_ae_analysis.db).
  2. Load the raw NHS England CSV unchanged into stg_ae_raw (all TEXT).
  3. Run every script in sql/ in numeric order (00_..., 01_..., ...).
  4. Export the reporting views to outputs/tables/*.csv for Excel / Power BI / Tableau.

Uses only the Python standard library.
"""
import argparse
import csv
import sqlite3
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RAW_CSV = ROOT / "data" / "raw" / "ae_attendances_june_2026.csv"
DB_PATH = ROOT / "nhs_ae_analysis.db"
SQL_DIR = ROOT / "sql"
EXPORT_DIR = ROOT / "outputs" / "tables"

# Reporting views created in sql/ that are exported for BI tools
EXPORT_VIEWS = [
    "vw_data_quality_checks",
    "vw_region_summary",
    "vw_provider_scorecard",
    "vw_funnel_plot",
    "vw_breach_pareto",
    "vw_target_scenarios",
]


def load_raw(conn: sqlite3.Connection) -> int:
    with RAW_CSV.open(newline="", encoding="utf-8-sig") as f:
        reader = csv.reader(f)
        header = next(reader)
        rows = list(reader)
    cols = ", ".join(f'"{h}" TEXT' for h in header)
    conn.execute("DROP TABLE IF EXISTS stg_ae_raw")
    conn.execute(f"CREATE TABLE stg_ae_raw ({cols})")
    placeholders = ", ".join("?" for _ in header)
    conn.executemany(f"INSERT INTO stg_ae_raw VALUES ({placeholders})", rows)
    return len(rows)


def split_statements(sql: str):
    """Split a script into complete statements (handles ; inside strings/comments)."""
    buf = ""
    for line in sql.splitlines(keepends=True):
        buf += line
        if sqlite3.complete_statement(buf):
            if buf.strip():
                yield buf.strip()
            buf = ""
    if buf.strip() and not buf.strip().startswith(("--", "/*")):
        yield buf.strip()


def print_result(cur: sqlite3.Cursor, max_rows: int = 25) -> None:
    cols = [d[0] for d in cur.description]
    rows = cur.fetchall()
    widths = [max(len(str(c)), *(len(str(r[i])) for r in rows[:max_rows])) if rows else len(c)
              for i, c in enumerate(cols)]
    widths = [min(w, 40) for w in widths]
    line = " | ".join(str(c)[:40].ljust(w) for c, w in zip(cols, widths))
    print(line)
    print("-" * len(line))
    for r in rows[:max_rows]:
        print(" | ".join(str(v)[:40].ljust(w) for v, w in zip(r, widths)))
    if len(rows) > max_rows:
        print(f"... ({len(rows)} rows, first {max_rows} shown)")
    print()


def run_scripts(conn: sqlite3.Connection, show: bool) -> None:
    for script in sorted(SQL_DIR.glob("[0-9][0-9]_*.sql")):
        print(f"==> {script.name}")
        for stmt in split_statements(script.read_text(encoding="utf-8")):
            try:
                cur = conn.execute(stmt)
            except sqlite3.Error as exc:
                print(f"\nERROR in {script.name}: {exc}\n---\n{stmt[:600]}\n---")
                sys.exit(1)
            if cur.description and show:
                print_result(cur)
            elif cur.description:
                cur.fetchall()
        conn.commit()


def export_views(conn: sqlite3.Connection) -> None:
    EXPORT_DIR.mkdir(parents=True, exist_ok=True)
    for view in EXPORT_VIEWS:
        cur = conn.execute(f"SELECT * FROM {view}")
        out = EXPORT_DIR / f"{view.removeprefix('vw_')}.csv"
        with out.open("w", newline="", encoding="utf-8") as f:
            w = csv.writer(f)
            w.writerow([d[0] for d in cur.description])
            w.writerows(cur.fetchall())
        print(f"    exported {out.relative_to(ROOT)}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--show", action="store_true", help="print the result of every SELECT")
    args = parser.parse_args()

    if DB_PATH.exists():
        DB_PATH.unlink()
    conn = sqlite3.connect(DB_PATH)
    conn.execute("PRAGMA foreign_keys = ON")
    print(f"Loaded {load_raw(conn)} raw rows into stg_ae_raw")
    run_scripts(conn, args.show)
    export_views(conn)
    conn.close()
    print(f"Done. Database: {DB_PATH.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
