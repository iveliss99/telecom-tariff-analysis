-- ============================================================
-- ЧАСТЬ 1: КАЧЕСТВО ДАННЫХ (EDA)
-- ============================================================

-- 1. Первые 20 строк таблицы пользователей
SELECT *
FROM telecom.users
LIMIT 20;

-- 2. Проверка NULL в любом столбце
SELECT *
FROM telecom.users
WHERE age IS NULL OR churn_date IS NULL OR city IS NULL OR first_name IS NULL
   OR last_name IS NULL OR reg_date IS NULL OR tariff IS NULL
LIMIT 10;

-- 3. Доля активных клиентов (churn_date IS NULL)
SELECT SUM(CASE WHEN churn_date IS NULL THEN 1 ELSE 0 END) / CAST(COUNT(*) AS real)
FROM telecom.users;
-- Результат: 0.924

-- 4. Проверка: использовал ли клиент более одного тарифа
SELECT user_id, tariff
FROM telecom.users
WHERE churn_date IS NULL
GROUP BY user_id, tariff
HAVING COUNT(tariff) > 1;
-- Результат: записей нет — каждый клиент на одном тарифе

-- 5. Проверка NULL в таблице звонков
SELECT *
FROM telecom.calls
WHERE duration IS NULL OR call_date IS NULL;

-- 6. Минимальная и максимальная длительность звонка
SELECT MIN(duration) AS min_duration, MAX(duration) AS max_duration
FROM telecom.calls;
-- Результат: min=0, max=38

-- 7. Доля пропущенных звонков (duration = 0)
SELECT SUM(CASE WHEN duration = 0 THEN 1 ELSE 0 END) / COUNT(*)::real
FROM telecom.calls;
-- Результат: ~0.196


-- ============================================================
-- ЧАСТЬ 2 + 3: ПОДГОТОВКА ДАННЫХ И БИЗНЕС-РАСЧЁТЫ
-- ============================================================

-- Суммарная длительность разговоров клиента в месяц
WITH monthly_duration AS (
    SELECT user_id,
           DATE_TRUNC('month', call_date::timestamp)::date AS dt_month,
           CEIL(SUM(duration)) AS month_duration
    FROM telecom.calls
    GROUP BY user_id, dt_month
),
-- Суммарный интернет-трафик клиента в месяц
monthly_internet AS (
    SELECT user_id,
           DATE_TRUNC('month', session_date::timestamp)::date AS dt_month,
           SUM(mb_used) AS month_mb_traffic
    FROM telecom.internet
    GROUP BY user_id, dt_month
),
-- Количество сообщений клиента в месяц
monthly_sms AS (
    SELECT user_id,
           DATE_TRUNC('month', message_date::timestamp)::date AS dt_month,
           COUNT(message_date) AS month_sms
    FROM telecom.messages
    GROUP BY user_id, dt_month
),
-- Уникальные пары user_id + месяц по всем трём источникам
user_activity_months AS (
    SELECT user_id, dt_month FROM monthly_duration
    UNION
    SELECT user_id, dt_month FROM monthly_internet
    UNION
    SELECT user_id, dt_month FROM monthly_sms
),
-- Сводная таблица активности клиента по месяцам
users_stat AS (
    SELECT u.user_id, u.dt_month,
           md.month_duration,
           mi.month_mb_traffic,
           ms.month_sms
    FROM user_activity_months AS u
    LEFT JOIN monthly_duration AS md ON u.user_id = md.user_id AND u.dt_month = md.dt_month
    LEFT JOIN monthly_internet AS mi ON u.user_id = mi.user_id AND u.dt_month = mi.dt_month
    LEFT JOIN monthly_sms AS ms     ON u.user_id = ms.user_id  AND u.dt_month = ms.dt_month
),
-- Превышение лимитов тарифа по каждому виду услуг
user_over_limits AS (
    SELECT us.user_id, us.dt_month, tu.tariff,
           us.month_duration, us.month_mb_traffic, us.month_sms,
           CASE WHEN us.month_duration >= t.minutes_included
                THEN us.month_duration - t.minutes_included ELSE 0
           END AS duration_over,
           CASE WHEN us.month_mb_traffic >= t.mb_per_month_included
                THEN (us.month_mb_traffic - t.mb_per_month_included) / 1024::real ELSE 0
           END AS gb_traffic_over,
           CASE WHEN us.month_sms >= t.messages_included
                THEN us.month_sms - t.messages_included ELSE 0
           END AS sms_over
    FROM users_stat AS us
    LEFT JOIN telecom.users AS tu ON us.user_id = tu.user_id
    LEFT JOIN telecom.tariffs AS t ON tu.tariff = t.tariff_name
),
-- Ежемесячные траты клиента с учётом тарифа
users_costs AS (
    SELECT uol.user_id, uol.dt_month, uol.tariff,
           uol.month_duration, uol.month_mb_traffic, uol.month_sms,
           t.rub_monthly_fee,
           t.rub_monthly_fee
           + uol.duration_over    * t.rub_per_minute
           + uol.gb_traffic_over  * t.rub_per_gb
           + uol.sms_over         * t.rub_per_message AS total_cost
    FROM user_over_limits AS uol
    LEFT JOIN telecom.tariffs AS t ON uol.tariff = t.tariff_name
)

-- ЗАДАЧА 2: средние траты активных клиентов по тарифам
SELECT uc.tariff,
       COUNT(DISTINCT uc.user_id) AS total_users,
       ROUND(AVG(uc.total_cost::numeric), 2) AS avg_total_cost
FROM users_costs AS uc
LEFT JOIN telecom.users AS tu ON uc.user_id = tu.user_id AND uc.tariff = tu.tariff
WHERE tu.churn_date IS NULL
GROUP BY uc.tariff;
-- Результат: Smart — 328 клиентов, 1206.10 ₽ / Ultra — 134 клиента, 2056.65 ₽

-- ЗАДАЧА 3: клиенты с переплатой сверх абонентской платы
-- (заменить SELECT выше на этот блок)
-- SELECT uc.tariff,
--        COUNT(DISTINCT uc.user_id) AS total_users,
--        ROUND(AVG(uc.total_cost::numeric), 2) AS avg_total_cost,
--        ROUND((AVG(uc.total_cost) - uc.rub_monthly_fee)::numeric, 2) AS overcost
-- FROM users_costs AS uc
-- LEFT JOIN telecom.users AS tu ON uc.user_id = tu.user_id AND uc.tariff = tu.tariff
-- WHERE tu.churn_date IS NULL AND uc.total_cost > uc.rub_monthly_fee
-- GROUP BY uc.tariff, uc.rub_monthly_fee;
-- Результат: Smart — 318 клиентов, переплата 883.42 ₽ / Ultra — 40 клиентов, 781.79 ₽
