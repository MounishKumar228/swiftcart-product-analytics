# SwiftCart — E-commerce Product Funnel & User Behaviour Analytics

An independent product analytics case study aligned to the kinds of questions in Zepto's Product Analyst I role. This is **not Zepto internal data**.

## Data
Kaggle: https://www.kaggle.com/datasets/mkechinov/ecommerce-events-history-in-cosmetics-Shop
Source credit: Michael Kechinov / REES46. Source period Oct 2019–Feb 2020. Events: view, cart, remove_from_cart, purchase.

## Stage 1: Setup and ingestion
1. Download any **one month** of events to start (for example, `2019-Oct.csv`). Larger datasets can be loaded later.
2. Install MySQL 8 and Python 3; run `pip install -r requirements.txt`.
3. Execute `01_create_schema.sql` in MySQL Workbench to create the DB and tables.
4. Set environment variables `MYSQL_HOST`, `MYSQL_PORT`, `MYSQL_USER`, `MYSQL_PASSWORD` (avoid hardcoding credentials).
5. Run `python 03_ingest_csv.py path/to/2019-Oct.csv --chunk-size 50000`.
6. Inspect raw-table counts and issues before executing the cleaning INSERT in `01_create_schema.sql`. Use a test month first; the cleaning INSERT is repeatable by event_id. Large imports can take time.
7. Run `02_funnel_queries.sql` for initial event-presence and sequential funnel metrics.

## Measurement warnings
- Event counts are not unique sessions or unique orders.
- Session-based funnel is sensitive to event order; compare presence-based and sequenced results.
- `purchase` is a purchased **item event**; reconstructing distinct orders requires a clearly documented assumption because a dedicated order ID is not included.
- Prices/currency must follow source metadata. Do **not** label as INR or call it Zepto revenue.
- User/session identifiers may be missing and should be excluded from relevant analysis with exclusion counts reported.
- Sessions can cross file boundaries; full-period analysis requires importing all desired months.
- Source dataset does **not** include experimental treatment assignments or checkout/payment instrumentation. Create a separately marked *simulated* experiment if needed.
- No business results or quantified improvements have been measured yet.

## Roadmap
- Stage 1: Data ingestion and event-quality checks.
- Stage 2: Document metric dictionary and build cleaned-session/approximate-order analytical marts.
- Stage 3: Conversion funnel, category drop-offs, cohort retention, repeat purchase rates and AOV proxies.
- Stage 4: Python statistics and simulated A/B design with sample size and SRM checks.
- Stage 5: Power BI pages and decision memo.
- Stage 6: GitHub documentation with tested SQL, data dictionary, limitations, screenshots and interview walkthrough.

## Suggested test targets (not results)
- Reconcile event counts between raw and clean by event type and month.
- Zero duplicate primary keys in cleaned tables.
- Consistent date boundaries for cohort and funnel calculations.
- All KPI denominators documented and zero-safe.
