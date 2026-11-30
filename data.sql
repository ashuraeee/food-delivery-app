-- =====================================================================
-- СЕРВИС ДОСТАВКИ ЕДЫ — ТЕСТОВЫЕ ДАННЫЕ
-- Файл: data.sql   (запускать после schema.sql и triggers.sql)
--
-- Объём: 6 ресторанов, 33 блюда, 12 клиентов, 16 адресов, 6 курьеров,
--        3 промокода, 33 заказа, отзывы, история статусов и цен.
-- Все даты считаются ОТ ТЕКУЩЕГО МОМЕНТА (now() - N дней), поэтому
-- запросы «за последний месяц / 30 дней» дают результат в любой день.
-- Данные вносятся через триггеры: суммы, рейтинги, история статусов
-- и цены на момент заказа заполняются автоматически.
-- =====================================================================

BEGIN;

-- ---------------------------------------------------------------------
-- Категории
-- ---------------------------------------------------------------------
INSERT INTO categories (category_id, name, sort_order) VALUES
    (1, 'Салаты',  1),
    (2, 'Супы',    2),
    (3, 'Горячее', 3),
    (4, 'Десерты', 4),
    (5, 'Напитки', 5);

-- ---------------------------------------------------------------------
-- Рестораны (№6 временно закрыт)
-- ---------------------------------------------------------------------
INSERT INTO restaurants (restaurant_id, name, address, phone, is_open) VALUES
    (1, 'Дастархан',    'г. Алматы, пр. Абая, 52',          '+77272500101', TRUE),
    (2, 'Bella Pasta',  'г. Алматы, ул. Панфилова, 98',      '+77272500202', TRUE),
    (3, 'Сакура Роллс', 'г. Алматы, пр. Достык, 105',        '+77272500303', TRUE),
    (4, 'Бургер Хаус',  'г. Алматы, ул. Сатпаева, 30А',      '+77272500404', TRUE),
    (5, 'Green Bowl',   'г. Алматы, ул. Кабанбай батыра, 77', '+77272500505', TRUE),
    (6, 'Пекарня Батон','г. Алматы, ул. Жибек Жолы, 64',     '+77272500606', FALSE);

-- График работы (1 = Пн ... 7 = Вс)
INSERT INTO restaurant_schedules (restaurant_id, day_of_week, open_time, close_time)
SELECT 1, d, '10:00'::TIME, '23:00'::TIME FROM generate_series(1, 7) d            -- ежедневно 10–23
UNION ALL
SELECT 2, d, '11:00', '22:00' FROM generate_series(1, 5) d            -- Пн–Пт 11–22
UNION ALL
SELECT 2, d, '12:00', '23:00' FROM generate_series(6, 7) d            -- Сб–Вс 12–23
UNION ALL
SELECT 3, d, '12:00', '02:00' FROM generate_series(1, 7) d            -- до 2 ночи
UNION ALL
SELECT 4, d, '09:00', '22:00' FROM generate_series(1, 7) d
UNION ALL
SELECT 5, d, '08:00', '20:00' FROM generate_series(1, 6) d            -- Пн–Сб
UNION ALL
SELECT 6, d, '07:00', '19:00' FROM generate_series(1, 5) d;           -- Пн–Пт

-- ---------------------------------------------------------------------
-- Блюда (33 шт.)
-- ---------------------------------------------------------------------
INSERT INTO dishes (dish_id, restaurant_id, category_id, name, description, price, weight_g) VALUES
    -- 1. Дастархан
    ( 1, 1, 3, 'Бешбармак',          'Домашняя лапша, конина и говядина, сорпа',  3900, 450),
    ( 2, 1, 3, 'Плов по-узбекски',   'Рис девзира, баранина, морковь',            2800, 400),
    ( 3, 1, 2, 'Сорпа',              'Наваристый бульон из баранины',             1600, 350),
    ( 4, 1, 1, 'Салат Ачичук',       'Томаты, лук, острый перец',                  900, 200),
    ( 5, 1, 5, 'Айран',              'Кисломолочный напиток, 0,5 л',               600, 500),
    ( 6, 1, 4, 'Баурсаки с мёдом',   'Подаются тёплыми',                           800, 150),
    -- 2. Bella Pasta
    ( 7, 2, 3, 'Паста Карбонара',    'Спагетти, бекон, яичный соус, пармезан',    3200, 320),
    ( 8, 2, 3, 'Пицца Маргарита',    'Томатный соус, моцарелла, базилик, 30 см',  3500, 550),
    ( 9, 2, 1, 'Салат Цезарь',       'Курица, романо, соус цезарь, крутоны',      2600, 250),
    (10, 2, 2, 'Минестроне',         'Итальянский овощной суп',                   1900, 300),
    (11, 2, 4, 'Тирамису',           'Маскарпоне, савоярди, кофе',                2200, 150),
    (12, 2, 5, 'Лимонад домашний',   'Лимон, мята, 0,4 л',                        1200, 400),
    -- 3. Сакура Роллс
    (13, 3, 3, 'Филадельфия ролл',   'Лосось, сливочный сыр, огурец, 8 шт.',      4200, 260),
    (14, 3, 3, 'Калифорния ролл',    'Краб, авокадо, икра масаго, 8 шт.',         3600, 240),
    (15, 3, 2, 'Мисо-суп',           'Тофу, вакамэ, зелёный лук',                 1300, 300),
    (16, 3, 1, 'Салат Чука',         'Водоросли чука, ореховый соус',             1700, 150),
    (17, 3, 3, 'Вок с курицей',      'Лапша удон, курица, овощи, терияки',        2900, 350),
    (18, 3, 5, 'Зелёный чай',        'Сенча, 0,4 л',                               700, 400),
    -- 4. Бургер Хаус
    (19, 4, 3, 'Чизбургер',          'Говяжья котлета, чеддер, соус',             2700, 280),
    (20, 4, 3, 'Двойной бургер',     'Две котлеты, бекон, чеддер',                3800, 380),
    (21, 4, 3, 'Картофель фри',      'Порция 150 г, соус на выбор',                900, 150),
    (22, 4, 3, 'Крылышки BBQ',       '8 шт., соус барбекю',                       2400, 300),
    (23, 4, 4, 'Милкшейк ванильный', '0,4 л',                                     1500, 400),
    (24, 4, 5, 'Кола 0,5',           'Газированный напиток',                       600, 500),
    -- 5. Green Bowl
    (25, 5, 1, 'Боул с лососем',     'Рис, лосось, авокадо, эдамаме',             3900, 380),
    (26, 5, 1, 'Боул с курицей',     'Киноа, курица гриль, овощи',                3100, 360),
    (27, 5, 1, 'Греческий салат',    'Фета, оливки, овощи',                       2100, 250),
    (28, 5, 2, 'Тыквенный крем-суп', 'Тыква, сливки, семечки',                    1800, 300),
    (29, 5, 4, 'Чиа-пудинг',         'Кокосовое молоко, манго',                   1600, 180),
    (30, 5, 5, 'Смузи ягодный',      'Клубника, банан, йогурт, 0,4 л',            1700, 400),
    -- 6. Пекарня Батон (закрыта)
    (31, 6, 4, 'Круассан',           'Сливочное масло',                            700, 80),
    (32, 6, 4, 'Синнабон',           'Корица, сливочный крем',                     1100, 120),
    (33, 6, 5, 'Капучино',           '0,3 л',                                     1000, 300);

-- ---------------------------------------------------------------------
-- Клиенты (12) и адреса (16). Клиенты 11 и 12 ещё ничего не заказывали.
-- ---------------------------------------------------------------------
INSERT INTO clients (client_id, name, phone, email, created_at) VALUES
    ( 1, 'Айдана Серикова',    '+77011112233', 'aidana.s@mail.kz',      now() - interval '120 days'),
    ( 2, 'Тимур Ахметов',      '+77022223344', 'timur.akh@gmail.com',   now() - interval '110 days'),
    ( 3, 'Мадина Касымова',    '+77053334455', 'madina.k@mail.ru',      now() - interval '100 days'),
    ( 4, 'Ерлан Жумабеков',    '+77074445566', 'erlan.zh@gmail.com',    now() - interval '95 days'),
    ( 5, 'Алия Нурланова',     '+77015556677', 'aliya.n@inbox.kz',      now() - interval '90 days'),
    ( 6, 'Данияр Оспанов',     '+77026667788', 'daniyar.o@gmail.com',   now() - interval '85 days'),
    ( 7, 'Камила Ибраева',     '+77057778899', 'kamila.i@mail.kz',      now() - interval '80 days'),
    ( 8, 'Арман Бекетов',      '+77078889900', 'arman.b@gmail.com',     now() - interval '75 days'),
    ( 9, 'Жанна Мусина',       '+77019990011', 'zhanna.m@mail.ru',      now() - interval '70 days'),
    (10, 'Руслан Исаев',       '+77021112244', 'ruslan.i@gmail.com',    now() - interval '68 days'),
    (11, 'Асель Тлеубаева',    '+77052223355', 'assel.t@mail.kz',       now() - interval '20 days'),
    (12, 'Нурсултан Абенов',   '+77073334466', 'nursultan.a@gmail.com', now() - interval '3 days');

INSERT INTO client_addresses (address_id, client_id, label, street, apartment, entrance, floor, comment) VALUES
    ( 1,  1, 'Дом',    'мкр. Самал-2, д. 58',        '41',  '2', 5,  'Домофон 41'),
    ( 2,  2, 'Дом',    'ул. Розыбакиева, 247',       '112', '3', 9,  NULL),
    ( 3,  3, 'Дом',    'ул. Толе би, 189',           '7',   '1', 2,  NULL),
    ( 4,  4, 'Дом',    'мкр. Орбита-3, д. 21',       '56',  '4', 6,  'Позвонить за 5 минут'),
    ( 5,  5, 'Дом',    'ул. Гагарина, 135',          '18',  '1', 4,  NULL),
    ( 6,  6, 'Дом',    'пр. Райымбека, 221',         '90',  '2', 8,  NULL),
    ( 7,  7, 'Дом',    'ул. Шевченко, 85',           '3',   '1', 1,  NULL),
    ( 8,  8, 'Дом',    'мкр. Аксай-4, д. 12',        '64',  '3', 7,  'Шлагбаум, код 1234'),
    ( 9,  9, 'Дом',    'ул. Байзакова, 280',         '25',  '2', 3,  NULL),
    (10, 10, 'Дом',    'ул. Манаса, 34',             '11',  '1', 3,  NULL),
    (11, 11, 'Дом',    'мкр. Жетысу-2, д. 70',       '33',  '2', 4,  NULL),
    (12, 12, 'Дом',    'ул. Сейфуллина, 410',        '5',   '1', 2,  NULL),
    (13,  1, 'Работа', 'пр. Аль-Фараби, 77/7, БЦ Esentai', NULL, NULL, 12, 'Ресепшн'),
    (14,  2, 'Работа', 'ул. Фурманова, 240, офис 305', NULL, NULL, 3, NULL),
    (15,  3, 'Родители','мкр. Таугуль-1, д. 9',      '2',   '1', 1,  NULL),
    (16,  5, 'Работа', 'пр. Назарбаева, 223, БЦ',    NULL,  NULL, 6, NULL);

-- ---------------------------------------------------------------------
-- Курьеры (6). На время загрузки все на смене; в конце 5 и 6 уходят со смены.
-- ---------------------------------------------------------------------
INSERT INTO couriers (courier_id, name, phone, transport, is_on_shift) VALUES
    (1, 'Бауыржан Сапаров', '+77085550101', 'car',        TRUE),
    (2, 'Ильяс Кенжебаев',  '+77085550202', 'motorcycle', TRUE),
    (3, 'Максим Ли',        '+77085550303', 'bicycle',    TRUE),
    (4, 'Азамат Турсунов',  '+77085550404', 'walk',       TRUE),
    (5, 'Олжас Мухтаров',   '+77085550505', 'car',        TRUE),
    (6, 'Сергей Ким',       '+77085550606', 'bicycle',    TRUE);

-- ---------------------------------------------------------------------
-- Промокоды
-- ---------------------------------------------------------------------
INSERT INTO promo_codes (promo_code_id, code, discount_percent, min_order_amount, max_uses, valid_from, valid_to, is_active) VALUES
    (1, 'WELCOME10', 10,  3000, 1000, now() - interval '90 days', now() + interval '90 days', TRUE),
    (2, 'SUMMER20',  20,  5000,  500, now() - interval '200 days', now() - interval '100 days', TRUE),  -- просрочен
    (3, 'BIG15',     15, 10000, NULL, now() - interval '60 days', NULL,                       TRUE);

-- Синхронизируем последовательности SERIAL после вставок с явными id
DO $$ BEGIN
    PERFORM setval('restaurants_restaurant_id_seq', (SELECT MAX(restaurant_id) FROM restaurants)),
            setval('categories_category_id_seq',    (SELECT MAX(category_id)   FROM categories)),
            setval('dishes_dish_id_seq',            (SELECT MAX(dish_id)       FROM dishes)),
            setval('clients_client_id_seq',         (SELECT MAX(client_id)     FROM clients)),
            setval('client_addresses_address_id_seq',(SELECT MAX(address_id)   FROM client_addresses)),
            setval('couriers_courier_id_seq',       (SELECT MAX(courier_id)    FROM couriers)),
            setval('promo_codes_promo_code_id_seq', (SELECT MAX(promo_code_id) FROM promo_codes));
END $$;

-- ---------------------------------------------------------------------
-- ЗАКАЗЫ
-- План заказов: кто, где, когда (дней назад), до какого статуса довести,
-- курьер, чаевые, промокод и позиции «блюдо:кол-во».
-- Ниже DO-блок проводит каждый заказ по статусам через триггеры,
-- задавая реалистичное время каждого этапа.
-- ---------------------------------------------------------------------
CREATE TEMP TABLE order_plan (
    n           INTEGER PRIMARY KEY,
    client_id   INTEGER,
    restaurant  INTEGER,
    address_id  INTEGER,
    days_ago    NUMERIC,
    target      order_status,
    courier_id  INTEGER,
    tip         NUMERIC(10,2),
    promo       INTEGER,
    items       TEXT
) ON COMMIT DROP;

INSERT INTO order_plan VALUES
    ( 1,  1, 1,  1, 62,    'delivered',   1,  500, NULL, '1:2,3:1,5:2'),
    ( 2,  9, 2,  9, 58,    'delivered',   2,    0, NULL, '7:1,9:2'),
    ( 3, 10, 3, 10, 55,    'delivered',   3,  300, NULL, '13:2,15:1,18:2'),
    ( 4,  2, 4,  2, 50,    'delivered',   4,    0, NULL, '19:2,21:2,24:2'),
    ( 5,  9, 1,  9, 45,    'delivered',   5,  200, NULL, '2:1,4:1'),
    ( 6,  3, 5,  3, 44,    'delivered',   6,    0, NULL, '25:1,27:1,30:1'),
    ( 7, 10, 2, 10, 41,    'delivered',   1,    0, NULL, '8:2,10:1,12:2'),
    ( 8,  4, 3,  4, 38,    'cancelled',   NULL, 0, NULL, '14:1,16:2'),
    ( 9,  5, 1,  5, 35,    'delivered',   2,  500, NULL, '1:1,2:1,3:2'),
    (10,  6, 4,  6, 33,    'delivered',   3,    0, NULL, '20:2,22:1'),
    (11,  1, 2, 13, 30,    'delivered',   4,  300, NULL, '7:2,11:1'),
    (12,  7, 3,  7, 28,    'delivered',   5,    0, NULL, '13:1,14:1,17:2'),
    (13,  8, 5,  8, 26,    'delivered',   6, 1000, NULL, '26:2,28:1'),
    (14,  2, 1, 14, 24,    'delivered',   1,    0, 1,    '1:2,4:1,5:2'),
    (15,  3, 2,  3, 22,    'delivered',   2,  200, NULL, '9:1,10:2'),
    (16,  4, 4,  4, 20,    'delivered',   3,    0, NULL, '19:1,23:2'),
    (17,  5, 3,  5, 18,    'delivered',   4,    0, NULL, '15:2,18:1'),
    (18,  6, 5,  6, 15,    'delivered',   5,  300, NULL, '25:2,29:2'),
    (19,  1, 1,  1, 12,    'delivered',   6,  500, 3,    '1:3,2:2,3:2,4:2'),
    (20,  7, 2,  7, 10,    'delivered',   1,    0, NULL, '7:1,8:1,12:1'),
    (21,  8, 4,  8,  8,    'delivered',   2,    0, NULL, '21:3,24:3'),
    (22,  2, 3,  2,  6,    'delivered',   3,  200, NULL, '13:3,16:1'),
    (23,  3, 1, 15,  5,    'cancelled',   NULL, 0, NULL, '5:2'),           -- отменён после принятия
    (24,  4, 5,  4,  4,    'delivered',   4,    0, NULL, '27:2,30:2'),
    (25,  5, 2, 16,  3,    'delivered',   5,  500, NULL, '9:2,11:2'),
    (26,  6, 1,  6,  2,    'delivered',   6,    0, NULL, '2:2,3:1'),
    (27,  7, 4,  7,  1,    'delivered',   1,    0, NULL, '19:2,20:1'),
    (28,  8, 3,  8,  0.5,  'delivered',   2,  300, NULL, '14:2,17:1'),
    -- Активные заказы (сейчас в работе)
    (29,  3, 2,  3,  0.08, 'in_delivery', 1,    0, NULL, '8:1,10:1'),
    (30,  1, 3, 13,  0.05, 'ready',       2,    0, NULL, '13:1,18:1'),
    (31,  1, 4,  1,  0.03, 'cooking',     NULL, 0, NULL, '22:2'),
    (32,  2, 5,  2,  0.02, 'accepted',    NULL, 0, NULL, '26:1,28:1');

DO $$
DECLARE
    p        RECORD;
    v_id     INTEGER;
    v_t      TIMESTAMP;
    v_item   TEXT;
    v_steps  order_status[] := ARRAY['accepted','cooking','ready','in_delivery','delivered']::order_status[];
    -- минуты от предыдущего этапа: принят, готовится, готов, в пути, доставлен
    v_gap    INTEGER[];
    i        INTEGER;
BEGIN
    FOR p IN SELECT * FROM order_plan ORDER BY n LOOP
        v_t := date_trunc('minute', now() - p.days_ago * interval '1 day');

        INSERT INTO orders (client_id, restaurant_id, address_id, promo_code_id, created_at)
        VALUES (p.client_id, p.restaurant, p.address_id, p.promo, v_t)
        RETURNING order_id INTO v_id;

        -- Позиции (цена подставится триггером)
        FOREACH v_item IN ARRAY string_to_array(p.items, ',') LOOP
            INSERT INTO order_items (order_id, dish_id, quantity, price_at_order)
            VALUES (v_id, split_part(v_item, ':', 1)::INT, split_part(v_item, ':', 2)::INT, 1);
        END LOOP;

        IF p.target = 'cancelled' THEN
            IF p.n % 2 = 1 THEN   -- нечётные отменяем после принятия
                v_t := v_t + interval '3 minutes';
                UPDATE orders SET status = 'accepted', status_changed_at = v_t WHERE order_id = v_id;
            END IF;
            v_t := v_t + interval '4 minutes';
            UPDATE orders SET status = 'cancelled', status_changed_at = v_t WHERE order_id = v_id;
            CONTINUE;
        END IF;

        -- Время этапов немного различается от заказа к заказу
        v_gap := ARRAY[2 + p.n % 4,              -- принят
                       3 + p.n % 3,              -- начали готовить
                       15 + (p.n * 7) % 20,      -- готов
                       4 + p.n % 6,              -- курьер забрал
                       15 + (p.n * 11) % 30];    -- доставлен

        FOR i IN 1 .. array_length(v_steps, 1) LOOP
            EXIT WHEN array_position(v_steps, p.target) < i;

            -- Курьера назначаем, когда заказ готов
            IF v_steps[i] = 'ready' AND p.courier_id IS NOT NULL THEN
                UPDATE orders SET courier_id = p.courier_id WHERE order_id = v_id;
            END IF;

            v_t := v_t + v_gap[i] * interval '1 minute';
            UPDATE orders SET status = v_steps[i], status_changed_at = v_t WHERE order_id = v_id;
        END LOOP;

        IF p.tip > 0 THEN
            UPDATE orders SET tip_amount = p.tip WHERE order_id = v_id;
        END IF;
    END LOOP;
END $$;

-- ---------------------------------------------------------------------
-- История цен: подорожание бешбармака и пиццы (пишется триггером).
-- Старые заказы сохраняют старую цену в order_items.price_at_order.
-- ---------------------------------------------------------------------
UPDATE dishes SET price = 4200 WHERE dish_id = 1;
UPDATE dishes SET price = 3700 WHERE dish_id = 8;

-- Новый заказ после подорожания — в нём уже новая цена бешбармака
INSERT INTO orders (client_id, restaurant_id, address_id, comment, created_at)
VALUES (1, 1, 1, 'Без лука, пожалуйста', date_trunc('minute', now() - interval '10 minutes'));
INSERT INTO order_items (order_id, dish_id, quantity, price_at_order)
VALUES (currval('orders_order_id_seq'), 1, 1, 1),
       (currval('orders_order_id_seq'), 4, 2, 1);

-- Стоп-лист: баурсаки закончились
UPDATE dishes SET is_available = FALSE WHERE dish_id = 6;

-- Курьеры 5 и 6 закончили смену
UPDATE couriers SET is_on_shift = FALSE WHERE courier_id IN (5, 6);

-- ---------------------------------------------------------------------
-- ОТЗЫВЫ на доставленные заказы (рейтинг ресторанов пересчитает триггер)
-- Время отзыва = время доставки + 1–3 часа
-- ---------------------------------------------------------------------
INSERT INTO reviews (order_id, restaurant_rating, courier_rating, comment, created_at)
SELECT v.order_id, v.r_rating, v.c_rating, v.comment,
       h.changed_at + (1 + v.order_id % 3) * interval '1 hour'
FROM (VALUES
    ( 1, 5, 5, 'Бешбармак как у бабушки!'),
    ( 2, 4, 4, 'Вкусно, но паста остыла'),
    ( 3, 5, 5, 'Свежие роллы, быстро привезли'),
    ( 4, 4, 3, 'Курьер долго искал подъезд'),
    ( 5, 5, 5, NULL),
    ( 6, 5, 4, 'Отличные боулы'),
    ( 7, 4, 5, NULL),
    ( 9, 5, 5, 'Всё супер'),
    (10, 4, 4, NULL),
    (11, 4, 5, 'Тирамису — топ'),
    (12, 5, 4, NULL),
    (13, 5, 5, 'Спасибо за аккуратную доставку'),
    (14, 5, 4, NULL),
    (15, 3, 4, 'Суп был пересолен'),
    (16, 5, 5, NULL),
    (17, 4, 3, NULL),
    (18, 4, 5, 'Вкусно, но маленькие порции'),
    (19, 3, 4, 'Плов в этот раз суховат'),
    (20, 5, 5, 'Пицца горячая, отлично'),
    (21, 5, 4, NULL),
    (22, 3, 5, 'Роллы разваливались'),
    (24, 5, 5, NULL),
    (25, 5, 4, NULL),
    (26, 4, 5, NULL),
    (27, 4, 4, NULL),
    (28, 4, 5, 'Нормально')
) AS v(order_id, r_rating, c_rating, comment)
JOIN order_status_history h
  ON h.order_id = v.order_id AND h.new_status = 'delivered';

-- Синхронизация последовательности заказов уже сделана автоматически (SERIAL)

COMMIT;

-- Короткая сводка после загрузки
SELECT 'restaurants' AS table_name, COUNT(*) FROM restaurants
UNION ALL SELECT 'dishes',               COUNT(*) FROM dishes
UNION ALL SELECT 'clients',              COUNT(*) FROM clients
UNION ALL SELECT 'client_addresses',     COUNT(*) FROM client_addresses
UNION ALL SELECT 'couriers',             COUNT(*) FROM couriers
UNION ALL SELECT 'orders',               COUNT(*) FROM orders
UNION ALL SELECT 'order_items',          COUNT(*) FROM order_items
UNION ALL SELECT 'order_status_history', COUNT(*) FROM order_status_history
UNION ALL SELECT 'reviews',              COUNT(*) FROM reviews
UNION ALL SELECT 'dish_price_history',   COUNT(*) FROM dish_price_history;
