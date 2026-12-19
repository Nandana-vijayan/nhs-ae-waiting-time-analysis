# NHS England A&E Performance Analysis (SQL)

**End-to-end SQL analysis of 2.4 million A&E attendances across 192 NHS organisations, June 2026.**
Raw NHS England CSV → validated star schema → window-function rankings → statistical outlier detection → target scenario modelling → dashboard-ready outputs.

`SQL (SQLite)` · `Window functions` · `CTEs & recursive CTEs` · `Data modelling` · `Data quality testing` · `Funnel plots` · `Python` · `Power BI` · `DAX` · `Power Query` · `Excel`

---

## 1. Business problem

NHS England measures urgent care with the **4-hour A&E standard**: the share of patients admitted, transferred or discharged within 4 hours of arrival. The constitutional standard is 95%. The operational targets are **78% (March 2026)** and **82% (March 2027)**.

This project answers the questions a regional performance team or an ICB analyst would be asked:

| # | Stakeholder question | Script |
|---|---|---|
| Q1 | How far is England from each target, for all A&E types and for major EDs (Type 1)? | `03` |
| Q2–Q3 | Which regions perform worst, and how many extra patients would each need to see within 4 hours? | `03` |
| Q4–Q6 | How does each ED rank nationally and within its region? Who are the top and bottom 3? | `04` |
| Q7 | Are breaches concentrated in a few EDs (Pareto)? | `04` |
| Q8–Q9 | Which EDs are *genuine* statistical outliers rather than small and noisy? | `05` |
| Q10 | Does ED size or admission rate explain performance? | `05` |
| Q11–Q13 | Where are 12-hour trolley waits worst? Which EDs are under the most combined pressure? | `06` |
| Q14–Q15 | What breach reduction would reach 78% and 82%? Which providers matter most? | `08` |

## 2. Key findings

| Metric | Value |
|---|---|
| England, all A&E types, % within 4h | **75.03%**, 2.97 pp below the 78% target and 6.97 pp below 82% |
| England, Type 1 major EDs, % within 4h | **61.00%** |
| Extra patients needed within 4h to reach 78% / 82% | **72,420 / 169,941** in the month |
| Best / worst region (all types) | London **77.56%** / South West **70.93%** |
| Type 1 EDs rated Green (≥ 82%) | **10 of 121** (8%); South West and London have none |
| Patients waiting 12h+ from decision to admit | **49,466**; Midlands alone accounts for 25.3% |

**What the analysis shows**

1. **No region meets 78%.** London (77.6%) is closest. The South West is 4.1 pp below England and has the lowest Type 1 performance (54.9%).
2. **The problem is in major EDs.** Type 1 departments see 61% of patients but generate **94.7% of all 4-hour breaches**. UTCs, MIUs and walk-in centres see 96.7% of patients within 4 hours.
3. **Breaches are widespread, not concentrated.** It takes 39 EDs (32%) to account for half of all breaches and 78 EDs (64%) for 80%. Fixing a handful of "problem sites" cannot hit the target. Improvement has to be system-wide.
4. **Funnel plot, adjusted for overdispersion (φ = 5.85):** 52 EDs sit below the 99.8% control limit, which is beyond normal variation. The only z-score outliers (|z| > 2) are three specialist children's trusts, all on the high side. Sheffield Children's (90.8%) is the only IQR outlier.
5. **Size does not explain performance** (Pearson r = 0.09). Bed pressure is a stronger signal: EDs with more admissions waiting 12h+ tend to perform worse (r = −0.24).
6. **Scenario modelling.** A **15% breach reduction at every provider** reaches 78%. Reaching 82% needs **30%**. Alternatively, lifting just the **19 highest-impact providers** to 82% would take England past 78%.

> These are descriptive findings from a single month of published data. They show *where* performance differs, not *why*.

## 3. Visuals

| | |
|---|---|
| ![Regional performance](outputs/charts/01_regional_4hr_performance.png) | ![Funnel plot](outputs/charts/02_funnel_plot_type1_eds.png) |
| ![Pareto](outputs/charts/03_breach_pareto.png) | ![Scenarios](outputs/charts/04_target_scenarios.png) |

## 3b. Power BI dashboard

An interactive four-page Power BI report built on the same NHS England June 2026 A&E data.

![Power BI dashboard – NHS Overview](outputs/charts/powerbi_overview.png)

![Attendance vs waiting time](outputs/charts/powerbi_correlation.png)

| Page | What it shows |
|---|---|
| **1. NHS Overview** | National Type 1 attendance and waiting-time KPIs, regional comparison, an NHS region slicer and the count of organisations reporting Type 1 activity |
| **2. Organisation Details** | Organisation-level attendances and waiting times compared with the national rate, with conditional formatting and regional filtering |
| **3. Hospital Performance** | Drill-through to any NHS organisation: dynamic title, hospital KPIs, national benchmarks and percentage-point difference from the national rate |
| **4. Attendance vs Waiting Time** | Scatter chart of attendance volume against % over 4 hours, with a national benchmark, trend line and a Pearson correlation calculated in DAX |

**Power BI skills:** Power Query (CSV import, data types, filtering) · DAX (`SUM`, `DIVIDE`, `CALCULATE`, `REMOVEFILTERS`, `DISTINCTCOUNT`, `SELECTEDVALUE`, iterator functions) · slicers, drill-through and tooltips · KPI cards, conditional formatting and benchmarking

**Finding:** across the 121 organisations with Type 1 activity, the correlation between attendance volume and the share waiting over 4 hours is very weak (**r = −0.094**). This does not establish causation.

**Files:** [`NHS_AE_PowerBI_Dashboard.pbix`](NHS_AE_PowerBI_Dashboard.pbix) (editable report) · [`NHS_AE_PowerBI_Dashboard.pdf`](NHS_AE_PowerBI_Dashboard.pdf) (four-page PDF export)

**To open and refresh:** open the `.pbix` in Power BI Desktop. If refresh fails, open Power Query and point the Source step at `data/raw/ae_attendances_june_2026.csv` in this repo, then choose Close & Apply. Power Query excludes the national TOTAL row to prevent double counting.

## 4. Data model

The raw CSV is loaded unchanged into a staging table. SQL then cleans, types and models it into a star schema, with a semantic view that defines every KPI once.

```mermaid
erDiagram
    dim_region   ||--o{ dim_provider    : contains
    dim_provider ||--o{ fact_ae_monthly : reports
    dim_region {
        int  region_id PK
        text region_name
        text region_label
    }
    dim_provider {
        text org_code PK
        text org_name
        int  region_id FK
        text org_category
        text service_model
    }
    fact_ae_monthly {
        text period_start PK
        text org_code PK
        int  att_t1
        int  over4h_t1
        int  dta_wait_12h_plus
        int  emerg_adm_t1
    }
    ref_target {
        text target_code PK
        real pct_within_4h
    }
```

```
stg_ae_raw (raw CSV, TEXT)  ──►  dim_region, dim_provider, fact_ae_monthly   (typed, constrained)
                            ──►  ref_published_total                          (NHS TOTAL row, for reconciliation)
                                        │
                                        ▼
                              vw_provider_metrics  (semantic layer: one KPI definition)
                                        │
        ┌───────────────┬───────────────┼────────────────┬──────────────────┐
 vw_region_summary  vw_provider_scorecard  vw_funnel_plot  vw_breach_pareto  vw_target_scenarios
                                        │
                                        ▼
                         outputs/tables/*.csv  →  Power BI / Tableau / Excel
```

## 5. SQL techniques demonstrated

| Technique | Where |
|---|---|
| ELT staging, typed DDL, `PRIMARY KEY` / `FOREIGN KEY` / `CHECK` constraints, indexes | `00` |
| **Recursive CTE** (title-casing strings; generating a scenario grid) | `00`, `08` |
| Conditional aggregation (pivot) and `UNION ALL` (unpivot) | `01`, `02` |
| Automated **data-quality test suite** with PASS/WARN/FAIL and reconciliation to published totals | `02` |
| `ROW_NUMBER` duplicate detection, `GLOB` pattern validation | `02` |
| Parameter table + `CROSS JOIN` (targets are never hard-coded) | `03`, `07`, `08` |
| **Window functions:** `RANK`, `DENSE_RANK`, `ROW_NUMBER`, `NTILE`, `PERCENT_RANK`, `CUME_DIST` | `04`, `06` |
| **Window functions:** `LAG`, `LEAD`, `FIRST_VALUE`, `LAST_VALUE` with explicit `ROWS BETWEEN` frames | `04` |
| Named `WINDOW` clause; top-N per group without `QUALIFY` | `04` |
| Running totals and Pareto analysis | `04`, `08` |
| Median without a `MEDIAN()` function | `04` |
| **Funnel plot control limits** with Spiegelhalter overdispersion adjustment | `05` |
| Standard deviation, z-scores, IQR outliers and Pearson correlation in pure SQL | `05` |
| Weighted composite index from percentile ranks | `06` |
| Layered views (semantic layer → reporting views), RAG status logic | `00`, `07` |
| What-if scenario modelling | `08` |

## 6. Project structure

```
NHS_SQL_Portfolio/
├── data/raw/ae_attendances_june_2026.csv   # NHS England source file (unchanged)
├── sql/
│   ├── 00_build_data_model.sql             # staging → star schema → semantic view
│   ├── 01_data_exploration.sql
│   ├── 02_data_quality_checks.sql          # DQ scorecard + reconciliation
│   ├── 03_waiting_time_analysis.sql        # national & regional vs targets
│   ├── 04_window_functions_provider_ranking.sql
│   ├── 05_statistical_analysis.sql         # funnel plot, z-scores, IQR, correlation
│   ├── 06_patient_flow_admissions.sql      # 12h trolley waits, pressure index
│   ├── 07_reporting_views.sql              # dashboard-ready provider scorecard
│   └── 08_target_scenario_modelling.sql    # recursive-CTE what-if scenarios
├── python/
│   ├── run_pipeline.py                     # rebuilds everything from the CSV
│   └── make_charts.py
├── outputs/
│   ├── tables/                             # CSV exports for Power BI / Excel
│   └── charts/
├── archive/v1/                             # first version of this project
└── nhs_ae_analysis.db                      # built SQLite database
```

## 7. How to run

```bash
python python/run_pipeline.py          # build the database, run all SQL, export CSVs
python python/run_pipeline.py --show   # same, and print every query result
python python/make_charts.py           # regenerate charts (needs matplotlib)
```

Or open `nhs_ae_analysis.db` in **DB Browser for SQLite** and run any script in `sql/` (run `00` first). Requires SQLite 3.35+ for window and math functions.

## 8. Data and assumptions

- **Source:** NHS England, *A&E Attendances and Emergency Admissions*, June 2026 (revised), provider-level CSV. 193 rows: 192 organisations plus a national TOTAL row.
- The TOTAL row is kept out of the fact table to avoid double counting. It is used to **reconcile all 18 measures**, and all of them match exactly.
- **All types** = Type 1 + Type 2 + Other departments, including booked appointments. This matches NHS England's headline 4-hour basis.
- Provider-level rankings use **Type 1 EDs only** (121 trusts), so that like is compared with like.
- `org_category` is inferred from ODS code patterns, so it is an approximation.
- Targets live in `ref_target`. Check the latest NHS England planning guidance before quoting them.
- **Limitation:** this is a single month. The schema already supports multiple periods (`period_start` is part of the key). Adding more months would allow `LAG()`-based month-on-month trends and SPC charts.

## 9. What changed from v1

v1 (in `archive/v1/`) had three scripts with basic `SUM`/`GROUP BY` queries on a single flat table. v2 adds a modelled, constrained schema; an automated DQ suite with reconciliation; window functions throughout; statistical outlier detection; scenario modelling; reusable views; a one-command reproducible pipeline; and BI-ready exports.
