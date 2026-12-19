
# NHS England A&E Waiting Time Analysis — June 2026

## Project Overview

This project analyses NHS England Accident & Emergency (A&E) attendance and waiting-time data for June 2026 using SQL.

The analysis focuses on Type 1 A&E attendances and regional differences in the proportion exceeding four hours.

## Tools Used

- SQLite
- DB Browser for SQLite
- SQL
- Microsoft Excel — Regional waiting-time visualisation
- Power BI Desktop
- Power Query
- DAX

## Dataset

Source: NHS England — A&E Attendances and Emergency Admissions, June 2026.

The dataset contains 193 records, including one national summary row and 192 organisation-level records across seven NHS regions.

[Official NHS England A&E dataset — June 2026](https://www.england.nhs.uk/statistics/statistical-work-areas/ae-waiting-times-and-activity/ae-attendances-and-emergency-admissions-2026-27/)

## Data Quality Checks

The analysis checks for missing values, zero and negative attendance counts, invalid waiting-time counts, and organisation-code completeness.

## Key Findings

- Total Type 1 A&E attendances: **1,459,491**
- Attendances exceeding four hours: **569,187**
- National percentage exceeding four hours: **39.00%**
- Highest regional percentage: **South West (45.15%)**
- Lowest regional percentage: **South East (36.59%)**
- Difference between highest and lowest: **8.56 percentage points**


### Regional Waiting-Time Comparison

| NHS Region | Total Type 1 Attendances | Over 4 Hours | Percentage Over 4 Hours |
|---|---:|---:|---:|
| South West | 132,047 | 59,620 | 45.15% |
| North West | 207,819 | 86,577 | 41.66% |
| Midlands | 277,940 | 111,669 | 40.18% |
| London | 238,284 | 88,697 | 37.22% |
| North East and Yorkshire | 233,419 | 86,695 | 37.14% |
| East of England | 157,503 | 58,193 | 36.95% |
| South East | 212,479 | 77,736 | 36.59% |


### Analysis and Interpretation

The analysis found that **39.00% of Type 1 A&E attendances in England exceeded four hours** in June 2026, representing 569,187 out of 1,459,491 attendances.

The **South West recorded the highest percentage (45.15%)** of Type 1 attendances exceeding four hours, despite having the lowest total Type 1 attendance count among the seven regions, while the **South East recorded the lowest (36.59%)**, a difference of 8.56 percentage points.

Although the Midlands recorded the highest number of attendances exceeding four hours (111,669), the South West had the highest proportion. This highlights why percentage-based comparisons are important when analysing regions with different attendance volumes.

These findings identify regional differences in waiting times but do not establish the reasons behind them. Further analysis would be needed to investigate possible contributing factors.


## Regional Waiting-Time Visualisation

![NHS England Type 1 A&E regional waiting-time comparison, June 2026](nhs_ae_regional_waiting_times.png)

## Power BI Dashboard

An interactive four-page Power BI report was developed using the NHS England June 2026 A&E dataset.

### Dashboard Pages

**1. NHS Overview**
- National Type 1 attendance and waiting-time KPIs
- Regional waiting-time comparison
- Interactive NHS region slicer
- Count of organisations reporting Type 1 activity

**2. Organisation Details**
- Organisation-level attendance and waiting-time analysis
- Comparison against the national waiting-time rate
- Conditional formatting and regional filtering

**3. Hospital Performance**
- Drillthrough to individual NHS organisations
- Dynamic organisation names
- Hospital KPIs and national benchmarks
- Percentage-point differences from the national rate

**4. Attendance vs Waiting Time**
- Scatter chart comparing attendance volume and waiting-time percentage
- National benchmark and trend line
- Pearson correlation coefficient calculated using DAX

### Power BI Skills Demonstrated

- Power Query: CSV import, data types and filtering
- DAX: SUM, DIVIDE, CALCULATE, REMOVEFILTERS, DISTINCTCOUNT, SELECTEDVALUE and iterator functions
- Interactive slicers, drillthrough and tooltips
- KPI cards, conditional formatting and benchmarking
- Correlation analysis and data interpretation

### Additional Finding

The Pearson correlation between Type 1 attendance volume and the percentage exceeding four hours was **r = -0.094**, indicating a very weak negative linear relationship across 121 organisations with Type 1 activity.

This finding does not establish causation.

### Power BI Project Files

- `NHS_AE_PowerBI_Dashboard.pbix` — Editable Power BI report
- `NHS_AE_PowerBI_Report.pdf` — Exported four-page report

### Opening and Refreshing the Report

1. Download and open the `.pbix` file in Power BI Desktop.
2. Download the original NHS June 2026 CSV using the official dataset link above.
3. If data refresh fails, open Power Query and update the Source step to the location of the downloaded CSV.
4. Select Close & Apply and refresh the report.

The Power Query transformations exclude the national TOTAL row to prevent double-counting.

## Project Files

- `01_data_exploration.sql` — Initial data exploration and dataset structure
- `02_data_quality_checks.sql` — Missing values, invalid records and data validation
- `03_waiting_time_analysis.sql` — National and regional waiting-time analysis
- `nhs_ae_regional_visualisation.xlsx` — Editable Excel workbook containing the regional comparison chart
- `nhs_ae_regional_waiting_times.png` — Regional waiting-time visualisation

## Project Status

Completed initial SQL analysis, data quality validation, Excel visualisation and a four-page interactive Power BI report using NHS England June 2026 A&E data.


## How to Reproduce the Analysis

1. Download the June 2026 A&E attendance CSV from the official NHS England dataset page.
2. Open DB Browser for SQLite and create a new database.
3. Import the CSV using File > Import > Table from CSV file.
4. Name the imported table `nhs_ae_june_2026`.
5. Ensure the first CSV row is used as the column headers.
6. Verify that the imported table contains 193 records.
7. Run the SQL scripts in the following order:
   - `01_data_exploration.sql`
   - `02_data_quality_checks.sql`
   - `03_waiting_time_analysis.sql`

The analysis excludes the national `TOTAL` summary row from calculations to avoid double-counting.

