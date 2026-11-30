-- =====================================================================
-- СЕРВИС ДОСТАВКИ ЕДЫ — ТРИГГЕРЫ
-- Файл: triggers.sql   (запускать после schema.sql)
--
-- Обязательные (задание 3.1):
--   1. trg_check_order_item           — проверка позиции заказа
--   2. trg_recalc_order_total         — пересчёт суммы заказа
--   3. trg_update_restaurant_rating   — пересчёт рейтинга ресторана
-- Дополнительный (задание 3.2), Вариант A:
--   4. trg_check_status_transition + trg_log_order_status — контроль статусов и время этапов
-- Сверх задания:
--   5. trg_check_courier_assignment   — проверка курьера (Вариант B)
--   6. trg_validate_new_order, trg_calc_order_totals — промокоды и скидка (+5)
--   7. trg_log_dish_price             — история цен (+5)
--   8. trg_validate_review            — отзыв только на доставленный заказ
-- =====================================================================


-- =====================================================================
-- ТРИГГЕР 1. Проверка позиции заказа
-- При добавлении/изменении позиции:
--   * заказ существует и ещё в статусе 'created' (после принятия состав менять нельзя)
--   * блюдо существует и доступно (is_available = TRUE)
--   * блюдо из того же ресторана, что и заказ. Ресторан заказа хранится в
--     orders.restaurant_id, поэтому все позиции заказа гарантированно
--     из одного ресторана.
-- Заодно фиксирует цену блюда на момент заказа (price_at_order).
-- =====================================================================
CREATE OR REPLACE FUNCTION check_order_item()
RETURNS TRIGGER AS $$
DECLARE
    v_order_status     order_status;
    v_order_restaurant INTEGER;
    v_dish             RECORD;
    v_other_restaurant INTEGER;
BEGIN
    -- 1) Заказ
    SELECT status, restaurant_id
      INTO v_order_status, v_order_restaurant
      FROM orders
     WHERE order_id = NEW.order_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Заказ № % не найден', NEW.order_id;
    END IF;

    IF v_order_status <> 'created' THEN
        RAISE EXCEPTION 'Нельзя менять состав заказа № %: он уже в статусе "%"',
                        NEW.order_id, v_order_status;
    END IF;

    -- 2) Блюдо
    SELECT dish_id, name, restaurant_id, price, is_available
      INTO v_dish
      FROM dishes
     WHERE dish_id = NEW.dish_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Блюдо № % не найдено', NEW.dish_id;
    END IF;

    IF NOT v_dish.is_available THEN
        RAISE EXCEPTION 'Блюдо "%" (№ %) сейчас недоступно для заказа',
                        v_dish.name, v_dish.dish_id;
    END IF;

    -- 3) Тот же ресторан, что у заказа
    IF v_dish.restaurant_id <> v_order_restaurant THEN
        RAISE EXCEPTION 'Блюдо "%" принадлежит ресторану № %, а заказ № % оформлен в ресторане № %. В одном заказе — блюда только одного ресторана',
                        v_dish.name, v_dish.restaurant_id, NEW.order_id, v_order_restaurant;
    END IF;

    -- 3б) Дополнительная страховка: сверяем с уже добавленными позициями
    SELECT d.restaurant_id INTO v_other_restaurant
      FROM order_items oi
      JOIN dishes d ON d.dish_id = oi.dish_id
     WHERE oi.order_id = NEW.order_id
       AND oi.dish_id <> NEW.dish_id
       AND d.restaurant_id <> v_dish.restaurant_id
     LIMIT 1;

    IF FOUND THEN
        RAISE EXCEPTION 'В заказе № % уже есть блюда ресторана № %', NEW.order_id, v_other_restaurant;
    END IF;

    -- 4) Цена на момент заказа (история цен, +5)
    IF TG_OP = 'INSERT' OR NEW.dish_id <> OLD.dish_id THEN
        NEW.price_at_order := v_dish.price;
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_check_order_item
BEFORE INSERT OR UPDATE OF dish_id, quantity ON order_items
FOR EACH ROW
EXECUTE FUNCTION check_order_item();


-- =====================================================================
-- ТРИГГЕР 2. Пересчёт суммы заказа
-- После INSERT / UPDATE / DELETE позиции пересчитывает orders.subtotal
-- = SUM(цена × количество). Скидку и итог досчитывает триггер
-- trg_calc_order_totals на таблице orders (см. ниже).
-- UPDATE идёт в ДРУГУЮ таблицу (orders), поэтому бесконечного цикла нет.
-- =====================================================================
CREATE OR REPLACE FUNCTION recalc_order_total()
RETURNS TRIGGER AS $$
DECLARE
    v_order_id INTEGER;
BEGIN
    -- Какие заказы затронуты: при UPDATE позиция могла «переехать» в другой заказ
    FOR v_order_id IN
        SELECT DISTINCT id
          FROM unnest(ARRAY[
                   CASE WHEN TG_OP IN ('INSERT', 'UPDATE') THEN NEW.order_id END,
                   CASE WHEN TG_OP IN ('UPDATE', 'DELETE') THEN OLD.order_id END
               ]) AS id
         WHERE id IS NOT NULL
    LOOP
        UPDATE orders
           SET subtotal = COALESCE((SELECT SUM(oi.price_at_order * oi.quantity)
                                      FROM order_items oi
                                     WHERE oi.order_id = v_order_id), 0)
         WHERE order_id = v_order_id;
    END LOOP;

    RETURN NULL;   -- AFTER-триггер: возвращаемое значение игнорируется
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_recalc_order_total
AFTER INSERT OR UPDATE OR DELETE ON order_items
FOR EACH ROW
EXECUTE FUNCTION recalc_order_total();


-- =====================================================================
-- Скидка по промокоду и итог заказа (часть триггера 2 + промокоды, +5)
-- Срабатывает при изменении subtotal или промокода:
--   discount = subtotal × процент / 100, если subtotal >= min_order_amount
--   total    = subtotal - discount
-- =====================================================================
CREATE OR REPLACE FUNCTION calc_order_totals()
RETURNS TRIGGER AS $$
DECLARE
    v_percent  SMALLINT;
    v_min      NUMERIC(10,2);
BEGIN
    NEW.discount_amount := 0;

    IF NEW.promo_code_id IS NOT NULL THEN
        SELECT discount_percent, min_order_amount
          INTO v_percent, v_min
          FROM promo_codes
         WHERE promo_code_id = NEW.promo_code_id;

        IF FOUND AND NEW.subtotal >= v_min THEN
            NEW.discount_amount := ROUND(NEW.subtotal * v_percent / 100.0, 2);
        END IF;
    END IF;

    NEW.total_amount := NEW.subtotal - NEW.discount_amount;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_calc_order_totals
BEFORE INSERT OR UPDATE OF subtotal, promo_code_id ON orders
FOR EACH ROW
EXECUTE FUNCTION calc_order_totals();


-- =====================================================================
-- ТРИГГЕР 3. Обновление рейтинга ресторана
-- После добавления / изменения / удаления отзыва пересчитывает
-- restaurants.rating = среднее restaurant_rating по всем отзывам ресторана.
-- Нет отзывов -> NULL.
-- =====================================================================
CREATE OR REPLACE FUNCTION update_restaurant_rating()
RETURNS TRIGGER AS $$
DECLARE
    v_restaurant_id INTEGER;
BEGIN
    -- Ресторан находим через заказ (в отзыве хранится только order_id)
    SELECT o.restaurant_id INTO v_restaurant_id
      FROM orders o
     WHERE o.order_id = COALESCE(NEW.order_id, OLD.order_id);

    IF v_restaurant_id IS NULL THEN
        RETURN NULL;   -- заказ уже удалён (каскад) — пересчитывать нечего
    END IF;

    UPDATE restaurants
       SET rating = (SELECT ROUND(AVG(r.restaurant_rating), 1)
                       FROM reviews r
                       JOIN orders o ON o.order_id = r.order_id
                      WHERE o.restaurant_id = v_restaurant_id)
     WHERE restaurant_id = v_restaurant_id;

    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_update_restaurant_rating
AFTER INSERT OR UPDATE OF restaurant_rating OR DELETE ON reviews
FOR EACH ROW
EXECUTE FUNCTION update_restaurant_rating();


-- Отзыв можно оставить только на доставленный заказ
CREATE OR REPLACE FUNCTION validate_review()
RETURNS TRIGGER AS $$
DECLARE
    v_status order_status;
BEGIN
    SELECT status INTO v_status FROM orders WHERE order_id = NEW.order_id;

    IF v_status IS DISTINCT FROM 'delivered' THEN
        RAISE EXCEPTION 'Отзыв можно оставить только на доставленный заказ (заказ № % в статусе "%")',
                        NEW.order_id, COALESCE(v_status::text, 'не найден');
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_validate_review
BEFORE INSERT ON reviews
FOR EACH ROW
EXECUTE FUNCTION validate_review();


-- =====================================================================
-- Проверка нового заказа (BEFORE INSERT ON orders)
--   * заказ создаётся только в статусе 'created'
--   * ресторан открыт
--   * промокод активен, не просрочен и не исчерпан; used_count += 1
--   * время первого статуса = время создания
-- =====================================================================
CREATE OR REPLACE FUNCTION validate_new_order()
RETURNS TRIGGER AS $$
DECLARE
    v_is_open BOOLEAN;
    v_promo   RECORD;
BEGIN
    IF NEW.status <> 'created' THEN
        RAISE EXCEPTION 'Новый заказ должен иметь статус "created", получено "%"', NEW.status;
    END IF;

    SELECT is_open INTO v_is_open FROM restaurants WHERE restaurant_id = NEW.restaurant_id;
    IF v_is_open IS FALSE THEN
        RAISE EXCEPTION 'Ресторан № % временно закрыт и не принимает заказы', NEW.restaurant_id;
    END IF;

    IF NEW.promo_code_id IS NOT NULL THEN
        SELECT * INTO v_promo FROM promo_codes WHERE promo_code_id = NEW.promo_code_id FOR UPDATE;

        IF NOT v_promo.is_active
           OR NEW.created_at < v_promo.valid_from
           OR (v_promo.valid_to IS NOT NULL AND NEW.created_at > v_promo.valid_to) THEN
            RAISE EXCEPTION 'Промокод "%" неактивен или просрочен', v_promo.code;
        END IF;

        IF v_promo.max_uses IS NOT NULL AND v_promo.used_count >= v_promo.max_uses THEN
            RAISE EXCEPTION 'Промокод "%" уже использован максимальное число раз (%)',
                            v_promo.code, v_promo.max_uses;
        END IF;

        UPDATE promo_codes SET used_count = used_count + 1
         WHERE promo_code_id = NEW.promo_code_id;
    END IF;

    -- Сумму считают триггеры, вручную её задать нельзя
    NEW.subtotal          := 0;
    NEW.discount_amount   := 0;
    NEW.total_amount      := 0;
    NEW.status_changed_at := NEW.created_at;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_validate_new_order
BEFORE INSERT ON orders
FOR EACH ROW
EXECUTE FUNCTION validate_new_order();


-- =====================================================================
-- ТРИГГЕР 4 (Вариант A). Контроль статуса заказа
--   * разрешён только переход на СЛЕДУЮЩИЙ этап (без пропусков)
--   * «обратные» переходы запрещены
--   * из 'delivered' и 'cancelled' переходов нет (финальные статусы)
--   * отмена — только из 'created' и 'accepted' (до «готовится»)
--   * нельзя принять пустой заказ; нельзя отправить без курьера
--   * время смены статуса записывается автоматически
-- =====================================================================
CREATE OR REPLACE FUNCTION check_status_transition()
RETURNS TRIGGER AS $$
DECLARE
    v_old_pos INTEGER := array_position(enum_range(NULL::order_status), OLD.status);
    v_new_pos INTEGER := array_position(enum_range(NULL::order_status), NEW.status);
BEGIN
    IF NEW.status = OLD.status THEN
        RETURN NEW;
    END IF;

    IF OLD.status IN ('delivered', 'cancelled') THEN
        RAISE EXCEPTION 'Заказ № % уже в финальном статусе "%", менять статус нельзя',
                        OLD.order_id, OLD.status;
    END IF;

    IF NEW.status = 'cancelled' THEN
        IF OLD.status NOT IN ('created', 'accepted') THEN
            RAISE EXCEPTION 'Заказ № % нельзя отменить: он уже в статусе "%" (отмена возможна только до "cooking")',
                            OLD.order_id, OLD.status;
        END IF;
        -- Возвращаем использование промокода
        IF NEW.promo_code_id IS NOT NULL THEN
            UPDATE promo_codes SET used_count = GREATEST(used_count - 1, 0)
             WHERE promo_code_id = NEW.promo_code_id;
        END IF;
    ELSIF v_new_pos < v_old_pos THEN
        RAISE EXCEPTION 'Обратный переход статуса запрещён: "%" -> "%" (заказ № %)',
                        OLD.status, NEW.status, OLD.order_id;
    ELSIF v_new_pos > v_old_pos + 1 THEN
        RAISE EXCEPTION 'Нельзя пропускать этапы: "%" -> "%" (следующий этап: "%")',
                        OLD.status, NEW.status, (enum_range(NULL::order_status))[v_old_pos + 1];
    END IF;

    IF NEW.status = 'accepted' AND NEW.subtotal = 0 THEN
        RAISE EXCEPTION 'Нельзя принять пустой заказ № %', OLD.order_id;
    END IF;

    IF NEW.status = 'in_delivery' AND NEW.courier_id IS NULL THEN
        RAISE EXCEPTION 'Заказ № % нельзя передать в доставку: курьер не назначен', OLD.order_id;
    END IF;

    -- Время этапа: если явно не задано в UPDATE — текущее
    IF NEW.status_changed_at IS NOT DISTINCT FROM OLD.status_changed_at THEN
        NEW.status_changed_at := CURRENT_TIMESTAMP;
    END IF;

    IF NEW.status_changed_at < OLD.status_changed_at THEN
        RAISE EXCEPTION 'Время нового статуса (%) раньше предыдущего (%)',
                        NEW.status_changed_at, OLD.status_changed_at;
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_check_status_transition
BEFORE UPDATE OF status ON orders
FOR EACH ROW
EXECUTE FUNCTION check_status_transition();


-- Запись каждого этапа в журнал order_status_history
CREATE OR REPLACE FUNCTION log_order_status()
RETURNS TRIGGER AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO order_status_history (order_id, old_status, new_status, changed_at)
        VALUES (NEW.order_id, NULL, NEW.status, NEW.status_changed_at);
    ELSIF NEW.status IS DISTINCT FROM OLD.status THEN
        INSERT INTO order_status_history (order_id, old_status, new_status, changed_at)
        VALUES (NEW.order_id, OLD.status, NEW.status, NEW.status_changed_at);
    END IF;

    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_log_order_status
AFTER INSERT OR UPDATE OF status ON orders
FOR EACH ROW
EXECUTE FUNCTION log_order_status();


-- =====================================================================
-- ТРИГГЕР 5 (Вариант B, сверх задания). Проверка курьера при назначении
--   * курьер на смене
--   * у курьера нет другого активного заказа
--   * нельзя назначить курьера на завершённый / отменённый заказ
-- =====================================================================
CREATE OR REPLACE FUNCTION check_courier_assignment()
RETURNS TRIGGER AS $$
DECLARE
    v_on_shift     BOOLEAN;
    v_busy_order   INTEGER;
BEGIN
    IF NEW.courier_id IS NULL
       OR (TG_OP = 'UPDATE' AND NEW.courier_id IS NOT DISTINCT FROM OLD.courier_id) THEN
        RETURN NEW;
    END IF;

    IF NEW.status IN ('delivered', 'cancelled') THEN
        RAISE EXCEPTION 'Нельзя назначить курьера на заказ в статусе "%"', NEW.status;
    END IF;

    SELECT is_on_shift INTO v_on_shift FROM couriers WHERE courier_id = NEW.courier_id;
    IF NOT v_on_shift THEN
        RAISE EXCEPTION 'Курьер № % не на смене', NEW.courier_id;
    END IF;

    SELECT order_id INTO v_busy_order
      FROM orders
     WHERE courier_id = NEW.courier_id
       AND order_id  <> NEW.order_id
       AND status IN ('accepted', 'cooking', 'ready', 'in_delivery')
     LIMIT 1;

    IF FOUND THEN
        RAISE EXCEPTION 'Курьер № % уже выполняет активный заказ № %', NEW.courier_id, v_busy_order;
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_check_courier_assignment
BEFORE INSERT OR UPDATE OF courier_id ON orders
FOR EACH ROW
EXECUTE FUNCTION check_courier_assignment();


-- =====================================================================
-- ТРИГГЕР 6 (история цен, +5). Журнал изменения цены блюда
-- =====================================================================
CREATE OR REPLACE FUNCTION log_dish_price()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.price IS DISTINCT FROM OLD.price THEN
        INSERT INTO dish_price_history (dish_id, old_price, new_price)
        VALUES (NEW.dish_id, OLD.price, NEW.price);
    END IF;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_log_dish_price
AFTER UPDATE OF price ON dishes
FOR EACH ROW
EXECUTE FUNCTION log_dish_price();
