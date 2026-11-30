-- =====================================================================
-- СЕРВИС ДОСТАВКИ ЕДЫ — СХЕМА БАЗЫ ДАННЫХ (PostgreSQL 14+)
-- Файл: schema.sql
-- Запуск:  psql -d food_delivery -f schema.sql
-- Порядок: ENUM-типы -> таблицы без FK -> таблицы с FK -> представления
-- =====================================================================

SET client_min_messages = warning;   -- скрыть NOTICE при DROP IF EXISTS

-- Чтобы скрипт можно было запускать повторно
DROP VIEW  IF EXISTS courier_stats CASCADE;
DROP TABLE IF EXISTS reviews, order_status_history, order_items, orders,
                     dish_price_history, dishes, restaurant_schedules,
                     client_addresses, promo_codes, couriers, clients,
                     categories, restaurants CASCADE;
DROP TYPE  IF EXISTS order_status, transport_type CASCADE;

-- =====================================================================
-- ENUM-ТИПЫ
-- =====================================================================

-- Статусы заказа. Порядок значений = порядок жизненного цикла
-- (используется в триггере контроля статусов).
CREATE TYPE order_status AS ENUM (
    'created',      -- создан
    'accepted',     -- принят рестораном
    'cooking',      -- готовится
    'ready',        -- готов
    'in_delivery',  -- курьер в пути
    'delivered',    -- доставлен
    'cancelled'     -- отменён
);
COMMENT ON TYPE order_status IS 'Жизненный цикл заказа: created -> accepted -> cooking -> ready -> in_delivery -> delivered; отмена возможна только из created/accepted';

-- Вид транспорта курьера
CREATE TYPE transport_type AS ENUM ('walk', 'bicycle', 'motorcycle', 'car');
COMMENT ON TYPE transport_type IS 'Транспорт курьера: пешком, велосипед, мотоцикл, автомобиль';


-- =====================================================================
-- ТАБЛИЦЫ БЕЗ ВНЕШНИХ КЛЮЧЕЙ
-- =====================================================================

-- ================================================
-- Таблица: РЕСТОРАНЫ
-- Описание: Зарегистрированные в сервисе рестораны
-- ================================================
CREATE TABLE restaurants (
    restaurant_id  SERIAL        PRIMARY KEY,
    name           VARCHAR(200)  NOT NULL,
    address        VARCHAR(500)  NOT NULL,
    phone          VARCHAR(20),
    -- Средний рейтинг по отзывам. NULL = отзывов ещё нет.
    -- Пересчитывается триггером trg_update_restaurant_rating.
    rating         DECIMAL(2, 1),
    is_open        BOOLEAN       NOT NULL DEFAULT TRUE,
    created_at     TIMESTAMP     NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT chk_restaurant_rating CHECK (rating BETWEEN 1 AND 5),
    CONSTRAINT chk_restaurant_name   CHECK (length(trim(name)) > 0)
);
COMMENT ON TABLE  restaurants         IS 'Зарегистрированные рестораны';
COMMENT ON COLUMN restaurants.rating  IS 'Средний рейтинг 1.0–5.0 на основе отзывов (NULL — отзывов нет)';
COMMENT ON COLUMN restaurants.is_open IS 'TRUE — принимает заказы, FALSE — временно закрыт';

-- ================================================
-- Таблица: КАТЕГОРИИ БЛЮД
-- Описание: Справочник категорий (салаты, супы, ...)
-- ================================================
CREATE TABLE categories (
    category_id  SERIAL       PRIMARY KEY,
    name         VARCHAR(50)  NOT NULL UNIQUE,
    sort_order   SMALLINT     NOT NULL DEFAULT 0
);
COMMENT ON TABLE  categories            IS 'Справочник категорий блюд';
COMMENT ON COLUMN categories.sort_order IS 'Порядок вывода категории в меню';

-- ================================================
-- Таблица: КЛИЕНТЫ
-- ================================================
CREATE TABLE clients (
    client_id   SERIAL        PRIMARY KEY,
    name        VARCHAR(100)  NOT NULL,
    phone       VARCHAR(20)   NOT NULL UNIQUE,
    email       VARCHAR(255)  NOT NULL UNIQUE,
    created_at  TIMESTAMP     NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT chk_client_phone CHECK (phone ~ '^\+?[0-9]{10,15}$'),
    CONSTRAINT chk_client_email CHECK (email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$')
);
COMMENT ON TABLE  clients       IS 'Зарегистрированные клиенты';
COMMENT ON COLUMN clients.phone IS 'Телефон, уникален (используется для входа)';
COMMENT ON COLUMN clients.email IS 'Email, уникален';

-- ================================================
-- Таблица: КУРЬЕРЫ
-- ================================================
CREATE TABLE couriers (
    courier_id   SERIAL          PRIMARY KEY,
    name         VARCHAR(100)    NOT NULL,
    phone        VARCHAR(20)     NOT NULL UNIQUE,
    transport    transport_type  NOT NULL DEFAULT 'walk',
    is_on_shift  BOOLEAN         NOT NULL DEFAULT FALSE,
    created_at   TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT chk_courier_phone CHECK (phone ~ '^\+?[0-9]{10,15}$')
);
COMMENT ON TABLE  couriers             IS 'Курьеры сервиса. Статистика — в представлении courier_stats';
COMMENT ON COLUMN couriers.is_on_shift IS 'TRUE — курьер на смене и может получать заказы';

-- ================================================
-- Таблица: ПРОМОКОДЫ (доп. задание +5)
-- ================================================
CREATE TABLE promo_codes (
    promo_code_id     SERIAL         PRIMARY KEY,
    code              VARCHAR(30)    NOT NULL UNIQUE,
    discount_percent  SMALLINT       NOT NULL,
    min_order_amount  NUMERIC(10,2)  NOT NULL DEFAULT 0,
    max_uses          INTEGER,                     -- NULL = без ограничения
    used_count        INTEGER        NOT NULL DEFAULT 0,
    valid_from        TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    valid_to          TIMESTAMP,                   -- NULL = бессрочно
    is_active         BOOLEAN        NOT NULL DEFAULT TRUE,

    CONSTRAINT chk_promo_percent  CHECK (discount_percent BETWEEN 1 AND 100),
    CONSTRAINT chk_promo_min      CHECK (min_order_amount >= 0),
    CONSTRAINT chk_promo_uses     CHECK (max_uses IS NULL OR max_uses > 0),
    CONSTRAINT chk_promo_used     CHECK (used_count >= 0 AND (max_uses IS NULL OR used_count <= max_uses)),
    CONSTRAINT chk_promo_dates    CHECK (valid_to IS NULL OR valid_to > valid_from)
);
COMMENT ON TABLE  promo_codes                  IS 'Промокоды на скидку (процент от суммы заказа)';
COMMENT ON COLUMN promo_codes.min_order_amount IS 'Минимальная сумма заказа для применения скидки';
COMMENT ON COLUMN promo_codes.used_count       IS 'Сколько раз промокод уже применён (увеличивается триггером)';


-- =====================================================================
-- ТАБЛИЦЫ С ВНЕШНИМИ КЛЮЧАМИ
-- =====================================================================

-- ================================================
-- Таблица: ГРАФИК РАБОТЫ РЕСТОРАНА
-- Описание: Время работы по дням недели (Пн-Пт 10:00-22:00 и т.п.)
-- ================================================
CREATE TABLE restaurant_schedules (
    restaurant_id  INTEGER   NOT NULL
                   REFERENCES restaurants (restaurant_id) ON DELETE CASCADE,
    day_of_week    SMALLINT  NOT NULL,      -- 1 = Пн ... 7 = Вс (ISO)
    open_time      TIME      NOT NULL,
    close_time     TIME      NOT NULL,

    PRIMARY KEY (restaurant_id, day_of_week),
    CONSTRAINT chk_schedule_day CHECK (day_of_week BETWEEN 1 AND 7),
    -- close_time < open_time допустимо: ресторан работает после полуночи
    CONSTRAINT chk_schedule_time CHECK (open_time <> close_time)
);
COMMENT ON TABLE  restaurant_schedules             IS 'График работы ресторана по дням недели';
COMMENT ON COLUMN restaurant_schedules.day_of_week IS 'День недели по ISO: 1 — понедельник, 7 — воскресенье';
COMMENT ON COLUMN restaurant_schedules.close_time  IS 'Время закрытия; если меньше open_time — работа после полуночи';

-- ================================================
-- Таблица: БЛЮДА (меню)
-- ================================================
CREATE TABLE dishes (
    dish_id        SERIAL         PRIMARY KEY,
    restaurant_id  INTEGER        NOT NULL
                   REFERENCES restaurants (restaurant_id) ON DELETE CASCADE,
    category_id    INTEGER        NOT NULL
                   REFERENCES categories (category_id) ON DELETE RESTRICT,
    name           VARCHAR(200)   NOT NULL,
    description    TEXT,
    price          NUMERIC(10,2)  NOT NULL,
    weight_g       INTEGER        NOT NULL,
    is_available   BOOLEAN        NOT NULL DEFAULT TRUE,
    created_at     TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT chk_dish_price  CHECK (price > 0),
    CONSTRAINT chk_dish_weight CHECK (weight_g > 0),
    -- В одном ресторане не может быть двух блюд с одинаковым названием
    CONSTRAINT uq_dish_name_per_restaurant UNIQUE (restaurant_id, name)
);
COMMENT ON TABLE  dishes              IS 'Блюда в меню ресторанов. Каждое блюдо принадлежит одному ресторану';
COMMENT ON COLUMN dishes.price        IS 'Текущая цена в тенге; цена на момент заказа хранится в order_items';
COMMENT ON COLUMN dishes.weight_g     IS 'Вес порции в граммах';
COMMENT ON COLUMN dishes.is_available IS 'FALSE — временно недоступно (стоп-лист)';

-- ================================================
-- Таблица: ИСТОРИЯ ЦЕН БЛЮД (доп. задание +5)
-- ================================================
CREATE TABLE dish_price_history (
    price_history_id  SERIAL         PRIMARY KEY,
    dish_id           INTEGER        NOT NULL
                      REFERENCES dishes (dish_id) ON DELETE CASCADE,
    old_price         NUMERIC(10,2)  NOT NULL,
    new_price         NUMERIC(10,2)  NOT NULL,
    changed_at        TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT chk_price_hist CHECK (old_price > 0 AND new_price > 0)
);
COMMENT ON TABLE dish_price_history IS 'Журнал изменений цен блюд (заполняется триггером)';

-- ================================================
-- Таблица: АДРЕСА КЛИЕНТОВ
-- ================================================
CREATE TABLE client_addresses (
    address_id  SERIAL        PRIMARY KEY,
    client_id   INTEGER       NOT NULL
                REFERENCES clients (client_id) ON DELETE CASCADE,
    label       VARCHAR(50),                -- «Дом», «Работа»
    city        VARCHAR(100)  NOT NULL DEFAULT 'Алматы',
    street      VARCHAR(300)  NOT NULL,     -- улица и дом
    apartment   VARCHAR(20),
    entrance    VARCHAR(10),
    floor       SMALLINT,
    comment     VARCHAR(500),
    is_active   BOOLEAN       NOT NULL DEFAULT TRUE,

    -- Нужен для составного FK из orders: адрес обязан принадлежать клиенту заказа
    CONSTRAINT uq_address_client UNIQUE (address_id, client_id)
);
COMMENT ON TABLE  client_addresses           IS 'Сохранённые адреса доставки клиентов (у клиента их может быть несколько)';
COMMENT ON COLUMN client_addresses.is_active IS 'FALSE — клиент удалил адрес из списка (строка остаётся для истории заказов)';

-- ================================================
-- Таблица: ЗАКАЗЫ
-- ================================================
CREATE TABLE orders (
    order_id           SERIAL         PRIMARY KEY,
    client_id          INTEGER        NOT NULL
                       REFERENCES clients (client_id) ON DELETE RESTRICT,
    restaurant_id      INTEGER        NOT NULL
                       REFERENCES restaurants (restaurant_id) ON DELETE RESTRICT,
    address_id         INTEGER        NOT NULL,
    courier_id         INTEGER
                       REFERENCES couriers (courier_id) ON DELETE SET NULL,
    promo_code_id      INTEGER
                       REFERENCES promo_codes (promo_code_id) ON DELETE SET NULL,
    status             order_status   NOT NULL DEFAULT 'created',
    subtotal           NUMERIC(10,2)  NOT NULL DEFAULT 0,  -- сумма позиций
    discount_amount    NUMERIC(10,2)  NOT NULL DEFAULT 0,  -- скидка по промокоду
    total_amount       NUMERIC(10,2)  NOT NULL DEFAULT 0,  -- к оплате
    tip_amount         NUMERIC(10,2)  NOT NULL DEFAULT 0,  -- чаевые курьеру
    comment            VARCHAR(500),
    created_at         TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    status_changed_at  TIMESTAMP      NOT NULL DEFAULT CURRENT_TIMESTAMP,

    -- Адрес доставки обязан принадлежать именно этому клиенту
    CONSTRAINT fk_order_address FOREIGN KEY (address_id, client_id)
        REFERENCES client_addresses (address_id, client_id) ON DELETE RESTRICT,

    CONSTRAINT chk_order_amounts CHECK (subtotal >= 0 AND discount_amount >= 0
                                        AND total_amount >= 0 AND tip_amount >= 0),
    CONSTRAINT chk_order_total   CHECK (total_amount = subtotal - discount_amount),
    -- «Курьер в пути» без курьера невозможно
    -- (у доставленного заказа courier_id может стать NULL, если курьера удалили)
    CONSTRAINT chk_order_courier CHECK (status <> 'in_delivery' OR courier_id IS NOT NULL)
);
COMMENT ON TABLE  orders                   IS 'Заказы клиентов. Все блюда заказа — из одного ресторана (restaurant_id)';
COMMENT ON COLUMN orders.restaurant_id     IS 'Ресторан заказа; триггер не даёт добавить блюдо другого ресторана';
COMMENT ON COLUMN orders.address_id        IS 'Один из сохранённых адресов клиента (составной FK)';
COMMENT ON COLUMN orders.courier_id        IS 'Назначенный курьер (NULL — ещё не назначен)';
COMMENT ON COLUMN orders.subtotal          IS 'Сумма (цена × количество) по позициям; считается триггером';
COMMENT ON COLUMN orders.total_amount      IS 'Итог к оплате = subtotal - discount_amount; считается триггером';
COMMENT ON COLUMN orders.tip_amount        IS 'Чаевые курьеру';
COMMENT ON COLUMN orders.status_changed_at IS 'Время последней смены статуса; полная история — в order_status_history';

-- ================================================
-- Таблица: ПОЗИЦИИ ЗАКАЗА (связь M:N заказ <-> блюдо)
-- ================================================
CREATE TABLE order_items (
    order_id        INTEGER        NOT NULL
                    REFERENCES orders (order_id) ON DELETE CASCADE,
    dish_id         INTEGER        NOT NULL
                    REFERENCES dishes (dish_id) ON DELETE RESTRICT,
    quantity        INTEGER        NOT NULL DEFAULT 1,
    price_at_order  NUMERIC(10,2)  NOT NULL,   -- цена блюда в момент заказа

    PRIMARY KEY (order_id, dish_id),           -- составной ключ
    CONSTRAINT chk_item_quantity CHECK (quantity > 0),
    CONSTRAINT chk_item_price    CHECK (price_at_order > 0)
);
COMMENT ON TABLE  order_items                IS 'Позиции заказа: какое блюдо и в каком количестве (связующая таблица M:N)';
COMMENT ON COLUMN order_items.price_at_order IS 'Цена блюда на момент заказа (подставляется триггером), не меняется при смене цены в меню';

-- ================================================
-- Таблица: ИСТОРИЯ СТАТУСОВ ЗАКАЗА
-- Описание: Время каждого этапа заказа
-- ================================================
CREATE TABLE order_status_history (
    history_id   SERIAL        PRIMARY KEY,
    order_id     INTEGER       NOT NULL
                 REFERENCES orders (order_id) ON DELETE CASCADE,
    old_status   order_status,                 -- NULL для первой записи (создание)
    new_status   order_status  NOT NULL,
    changed_at   TIMESTAMP     NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT uq_order_status UNIQUE (order_id, new_status)  -- каждый этап — один раз
);
COMMENT ON TABLE order_status_history IS 'Журнал смены статусов заказа: время каждого этапа (заполняется триггером)';

-- ================================================
-- Таблица: ОТЗЫВЫ
-- ================================================
CREATE TABLE reviews (
    review_id          SERIAL     PRIMARY KEY,
    order_id           INTEGER    NOT NULL UNIQUE
                       REFERENCES orders (order_id) ON DELETE CASCADE,
    restaurant_rating  SMALLINT   NOT NULL,
    courier_rating     SMALLINT,
    comment            TEXT,
    created_at         TIMESTAMP  NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT chk_review_restaurant_rating CHECK (restaurant_rating BETWEEN 1 AND 5),
    CONSTRAINT chk_review_courier_rating    CHECK (courier_rating BETWEEN 1 AND 5)
);
COMMENT ON TABLE  reviews                   IS 'Отзывы клиентов о выполненных заказах (один отзыв на заказ)';
COMMENT ON COLUMN reviews.order_id          IS 'Заказ; через него известны клиент, ресторан и курьер';
COMMENT ON COLUMN reviews.restaurant_rating IS 'Оценка ресторана 1–5';
COMMENT ON COLUMN reviews.courier_rating    IS 'Оценка курьера 1–5 (необязательно)';


-- =====================================================================
-- ПРЕДСТАВЛЕНИЕ: СТАТИСТИКА КУРЬЕРОВ
-- Считается «на лету» из заказов и отзывов — без дублирования данных
-- =====================================================================
CREATE VIEW courier_stats AS
SELECT
    c.courier_id,
    c.name,
    c.transport,
    c.is_on_shift,
    COUNT(o.order_id)                                         AS delivered_orders,
    COALESCE(SUM(o.tip_amount), 0)                            AS total_tips,
    ROUND(AVG(r.courier_rating), 2)                           AS avg_courier_rating,
    ROUND(AVG(EXTRACT(EPOCH FROM (h_del.changed_at - h_way.changed_at)) / 60), 1)
                                                              AS avg_trip_minutes
FROM couriers c
LEFT JOIN orders o
       ON o.courier_id = c.courier_id AND o.status = 'delivered'
LEFT JOIN reviews r ON r.order_id = o.order_id
LEFT JOIN order_status_history h_way
       ON h_way.order_id = o.order_id AND h_way.new_status = 'in_delivery'
LEFT JOIN order_status_history h_del
       ON h_del.order_id = o.order_id AND h_del.new_status = 'delivered'
GROUP BY c.courier_id;

COMMENT ON VIEW courier_stats IS 'Статистика курьера: доставки, чаевые, средняя оценка, среднее время в пути';


-- =====================================================================
-- ИНДЕКСЫ (Часть 5.1)
-- PostgreSQL сам индексирует только PRIMARY KEY и UNIQUE.
-- Внешние ключи НЕ индексируются автоматически — индексы ниже ускоряют
-- запросы из queries.sql, JOIN-ы и проверки ON DELETE.
-- Подробные замеры — в optimization.md.
-- =====================================================================

-- Индекс для запроса №1 (открытые рестораны по рейтингу)
-- Ускоряет: WHERE is_open = TRUE ORDER BY rating DESC
-- Почему эти колонки: сортировка идёт по rating — индекс уже упорядочен,
--   отдельная сортировка не нужна.
-- Тип: ЧАСТИЧНЫЙ (WHERE is_open) — закрытые рестораны в индекс не попадают.
CREATE INDEX idx_restaurants_open_rating
    ON restaurants (rating DESC NULLS LAST)
    WHERE is_open = TRUE;

-- Индекс для запроса №2 (меню ресторана по категориям)
-- Ускоряет: WHERE restaurant_id = ? + JOIN с categories
-- Почему эти колонки: сначала фильтр по ресторану, затем группировка
--   по категории. (restaurant_id, category_id) покрывает оба шага.
-- Тип: СОСТАВНОЙ. Также ускоряет проверку FK при удалении ресторана.
CREATE INDEX idx_dishes_restaurant_category
    ON dishes (restaurant_id, category_id);

-- FK dishes.category_id: проверка ON DELETE RESTRICT при удалении категории
CREATE INDEX idx_dishes_category
    ON dishes (category_id);

-- Индекс для запросов №3 и №8 (заказы клиента, последний заказ клиента)
-- Ускоряет: WHERE client_id = ? ORDER BY created_at; MAX(created_at) GROUP BY client_id
-- Почему эти колонки: фильтр/группировка по client_id, внутри клиента —
--   заказы уже отсортированы по дате, MAX берётся из конца диапазона.
-- Тип: СОСТАВНОЙ.
CREATE INDEX idx_orders_client_created
    ON orders (client_id, created_at);

-- Индекс для запроса №4 (заказы за последний месяц)
-- Ускоряет: WHERE created_at >= now() - 1 month
-- Почему эта колонка: диапазонный фильтр по дате отбирает ~3% строк.
-- Тип: ОБЫЧНЫЙ B-tree (подходит для диапазонов >=, <, BETWEEN).
CREATE INDEX idx_orders_created
    ON orders (created_at);

-- Индекс для запроса №4 (JOIN order_items -> dishes) и FK order_items.dish_id
-- Почему: составной PK (order_id, dish_id) не помогает искать по dish_id
--   (dish_id — второй столбец).
-- Тип: ОБЫЧНЫЙ.
CREATE INDEX idx_order_items_dish
    ON order_items (dish_id);

-- FK orders.restaurant_id: заказы ресторана, проверка ON DELETE RESTRICT.
-- Запрос №5 (средний чек) читает ~97% заказов — для него оптимален
--   Seq Scan, индекс не поможет (см. optimization.md).
-- Тип: ОБЫЧНЫЙ.
CREATE INDEX idx_orders_restaurant
    ON orders (restaurant_id);

-- Индекс для запроса №6 и триггера проверки курьера (Вариант B)
-- Ускоряет: поиск активного заказа курьера
-- Почему: активных заказов единицы процентов — индекс маленький и быстрый.
-- Тип: ЧАСТИЧНЫЙ (только активные статусы).
CREATE INDEX idx_orders_courier_active
    ON orders (courier_id)
    WHERE status IN ('accepted', 'cooking', 'ready', 'in_delivery');

-- FK orders.courier_id (ON DELETE SET NULL при удалении курьера), статистика курьера
CREATE INDEX idx_orders_courier
    ON orders (courier_id);

-- Индекс для запроса №7 (время доставки)
-- Ускоряет: JOIN order_status_history ... AND new_status = 'delivered'
-- Почему: из всей истории (6 строк на заказ) нужна одна строка —
--   этап «доставлен»; changed_at в INCLUDE — Index Only Scan.
-- Тип: ЧАСТИЧНЫЙ + ПОКРЫВАЮЩИЙ.
CREATE INDEX idx_status_history_delivered
    ON order_status_history (order_id) INCLUDE (changed_at)
    WHERE new_status = 'delivered';

-- Индекс для запроса №9 (отзывы за прошлый и текущий месяц)
-- Ускоряет: WHERE created_at >= начало прошлого месяца
-- Почему: фильтр по дате отзыва отбирает 2 месяца из всей истории;
--   order_id и restaurant_rating в INCLUDE — таблицу reviews не читаем.
-- Тип: ПОКРЫВАЮЩИЙ (INCLUDE).
CREATE INDEX idx_reviews_created
    ON reviews (created_at) INCLUDE (order_id, restaurant_rating);

-- FK client_addresses.client_id: адреса клиента
-- (UNIQUE (address_id, client_id) начинается с address_id и не подходит)
CREATE INDEX idx_client_addresses_client
    ON client_addresses (client_id);

-- FK dish_price_history.dish_id: история цен блюда
CREATE INDEX idx_dish_price_history_dish
    ON dish_price_history (dish_id, changed_at);
