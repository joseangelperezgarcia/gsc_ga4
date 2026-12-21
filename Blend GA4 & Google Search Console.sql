```sql
-- ============================================================
-- ⚙️ CONFIGURACIÓN
-- ============================================================

DECLARE ga4_project STRING DEFAULT 'joseangexxxxxx';
DECLARE ga4_dataset STRING DEFAULT 'analytics_3xxxxxxx9';

DECLARE gsc_project STRING DEFAULT 'joseangexxxxxxxxom';
DECLARE gsc_dataset STRING DEFAULT 'searchconsole';

DECLARE ga4_table STRING DEFAULT 'events_*';
DECLARE gsc_table STRING DEFAULT 'searchdata_url_impression';

DECLARE days_back INT64 DEFAULT 365;

DECLARE start_date DATE DEFAULT DATE_SUB(
  CURRENT_DATE('Europe/Madrid'),
  INTERVAL days_back DAY
);

DECLARE end_date DATE DEFAULT DATE_SUB(
  CURRENT_DATE('Europe/Madrid'),
  INTERVAL 1 DAY
);


-- ============================================================
-- 📊 CONSULTA PRINCIPAL
-- ============================================================

EXECUTE IMMEDIATE FORMAT("""

WITH

-- ============================================================
-- 1. GA4: EXTRACCIÓN DE EVENTOS
-- ============================================================

ga4_events AS (

  SELECT

    PARSE_DATE('%%Y%%m%%d', event_date) AS event_date,
    event_timestamp,
    user_pseudo_id,

    (
      SELECT value.int_value
      FROM UNNEST(event_params)
      WHERE key = 'ga_session_id'
    ) AS ga_session_id,

    event_name,

    (
      SELECT value.string_value
      FROM UNNEST(event_params)
      WHERE key = 'page_location'
    ) AS page_location,

    session_traffic_source_last_click
      .cross_channel_campaign.source AS session_source,

    session_traffic_source_last_click
      .cross_channel_campaign.medium AS session_medium,

    ecommerce.purchase_revenue AS purchase_revenue

  FROM `%s.%s.%s`

  WHERE

    _TABLE_SUFFIX BETWEEN
      FORMAT_DATE('%%Y%%m%%d', @start_date)
      AND FORMAT_DATE('%%Y%%m%%d', @end_date)

    AND user_pseudo_id IS NOT NULL

),


-- ============================================================
-- 2. GA4: CONSTRUCCIÓN DE SESIONES
-- ============================================================

ga4_sessions AS (

  SELECT

    user_pseudo_id,
    ga_session_id,

    COALESCE(
      MIN(IF(event_name = 'session_start', event_date, NULL)),
      MIN(event_date)
    ) AS date,

    ARRAY_AGG(
      IF(
        event_name = 'page_view',
        page_location,
        NULL
      )
      IGNORE NULLS
      ORDER BY event_timestamp
      LIMIT 1
    )[SAFE_OFFSET(0)] AS landing_page,

    ARRAY_AGG(
      session_source IGNORE NULLS
      LIMIT 1
    )[SAFE_OFFSET(0)] AS source,

    ARRAY_AGG(
      session_medium IGNORE NULLS
      LIMIT 1
    )[SAFE_OFFSET(0)] AS medium,

    COUNTIF(event_name = 'purchase') AS purchases,

    SUM(
      IF(event_name = 'purchase',
         IFNULL(purchase_revenue, 0),
         0)
    ) AS revenue

  FROM ga4_events

  WHERE ga_session_id IS NOT NULL

  GROUP BY
    user_pseudo_id,
    ga_session_id

),


-- ============================================================
-- 3. GA4: NORMALIZACIÓN DE LANDING PAGES
-- ============================================================

ga4_sessions_normalized AS (

  SELECT

    date,

    REGEXP_REPLACE(
      REGEXP_REPLACE(
        LOWER(
          REGEXP_EXTRACT(
            landing_page,
            r'^https?://[^/]+(/[^?#]*)'
          )
        ),
        r'/$',
        ''
      ),
      r'^$',
      '/'
    ) AS landing_path,

    source,
    medium,

    purchases,
    revenue

  FROM ga4_sessions

  WHERE landing_page IS NOT NULL

),


-- ============================================================
-- 4. GA4: SESIONES ORGÁNICAS POR LANDING Y DÍA
-- ============================================================

ga4_landing AS (

  SELECT

    date,
    landing_path,

    COUNT(*) AS organic_sessions,

    COUNTIF(purchases > 0) AS sessions_with_purchase,

    SUM(purchases) AS landing_purchases,

    SUM(revenue) AS landing_revenue

  FROM ga4_sessions_normalized

  WHERE

    source = 'google'
    AND medium = 'organic'

  GROUP BY
    date,
    landing_path

),


-- ============================================================
-- 5. GSC: KEYWORDS, URLS Y MÉTRICAS
-- ============================================================

gsc_keyword AS (

  SELECT

    data_date AS date,

    REGEXP_REPLACE(
      REGEXP_REPLACE(
        LOWER(
          REGEXP_EXTRACT(
            url,
            r'^https?://[^/]+(/[^?#]*)'
          )
        ),
        r'/$',
        ''
      ),
      r'^$',
      '/'
    ) AS landing_path,

    COALESCE(query, 'No disponible') AS query,

    SUM(clicks) AS clicks,

    SUM(impressions) AS impressions,

    SAFE_DIVIDE(
      SUM(clicks),
      SUM(impressions)
    ) AS ctr

  FROM `%s.%s.%s`

  WHERE

    data_date BETWEEN @start_date AND @end_date

    AND search_type = 'WEB'

    AND NOT CONTAINS_SUBSTR(url, '#')

  GROUP BY
    date,
    landing_path,
    query

),


-- ============================================================
-- 6. GSC: TOTAL DE CLICS POR LANDING Y DÍA
-- ============================================================

gsc_landing_totals AS (

  SELECT

    date,
    landing_path,

    SUM(clicks) AS total_landing_clicks

  FROM gsc_keyword

  GROUP BY
    date,
    landing_path

),


-- ============================================================
-- 7. UNIÓN GSC + GA4
-- ============================================================

joined_data AS (

  SELECT

    gsc.date,
    gsc.query,
    gsc.landing_path,

    gsc.clicks,
    gsc.impressions,
    gsc.ctr,

    totals.total_landing_clicks,

    SAFE_DIVIDE(
      gsc.clicks,
      totals.total_landing_clicks
    ) AS keyword_weight,

    IFNULL(ga4.organic_sessions, 0) AS organic_sessions,

    IFNULL(
      ga4.sessions_with_purchase,
      0
    ) AS sessions_with_purchase,

    IFNULL(
      ga4.landing_purchases,
      0
    ) AS landing_purchases,

    IFNULL(
      ga4.landing_revenue,
      0
    ) AS landing_revenue

  FROM gsc_keyword gsc

  LEFT JOIN gsc_landing_totals totals

    ON gsc.date = totals.date
    AND gsc.landing_path = totals.landing_path

  LEFT JOIN ga4_landing ga4

    ON gsc.date = ga4.date
    AND gsc.landing_path = ga4.landing_path

),


-- ============================================================
-- 8. ESTIMACIÓN DE CONVERSIONES POR KEYWORD
-- ============================================================

estimated_data AS (

  SELECT

    *,

    SAFE_MULTIPLY(
      landing_purchases,
      keyword_weight
    ) AS estimated_purchases,

    SAFE_MULTIPLY(
      landing_revenue,
      keyword_weight
    ) AS estimated_revenue

  FROM joined_data

)


-- ============================================================
-- 9. RESULTADO FINAL
-- ============================================================

SELECT

  date,

  query,

  landing_path AS landing_page,

  clicks,

  impressions,

  ctr,

  total_landing_clicks,

  keyword_weight,

  organic_sessions,

  sessions_with_purchase,

  landing_purchases,

  estimated_purchases,

  estimated_revenue,

  SAFE_DIVIDE(
    estimated_purchases,
    clicks
  ) AS estimated_conversion_rate,

  SAFE_DIVIDE(
    estimated_revenue,
    clicks
  ) AS estimated_revenue_per_click

FROM estimated_data

ORDER BY

  date DESC,
  estimated_purchases DESC,
  clicks DESC

""",

  ga4_project,
  ga4_dataset,
  ga4_table,

  gsc_project,
  gsc_dataset,
  gsc_table

)

USING
  start_date AS start_date,
  end_date AS end_date;
```
