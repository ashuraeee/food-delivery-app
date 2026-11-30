# Простое веб-приложение "Доставка еды" (Flask + PostgreSQL)
from flask import Flask, render_template, request, redirect, url_for, flash
import psycopg2
import os
import psycopg2.extensions
from datetime import datetime

# Настройки подключения к базе данных (поменяйте под себя)
DB_NAME = 'food_delivery'
DB_USER = 'postgres'
DB_PASSWORD = 'postgres'
DB_HOST = 'localhost'
DB_PORT = 5432
# На хостинге (Render) база задаётся одной ссылкой в переменной DATABASE_URL
DATABASE_URL = os.environ.get('DATABASE_URL')

app = Flask(__name__, template_folder='.')
app.secret_key = 'student-secret-key'

# Все статусы заказа из ENUM order_status
STATUSES = ['created', 'accepted', 'cooking', 'ready', 'in_delivery', 'delivered', 'cancelled']


# ===== ЖУРНАЛ SQL: все команды изменений видны на странице /sql =====
SQL_LOG = []


def log_sql(text, kind):
    SQL_LOG.insert(0, {'time': datetime.now().strftime('%H:%M:%S'), 'sql': text, 'kind': kind})
    del SQL_LOG[80:]


# Курсор, который записывает каждую команду в журнал (BEGIN ставится перед первой командой)
class LogCursor(psycopg2.extensions.cursor):
    def execute(self, sql, params=None):
        text = self.mogrify(sql, params).decode()
        if self.connection.status == psycopg2.extensions.STATUS_READY:
            log_sql('BEGIN;', 'begin')
        try:
            result = super().execute(sql, params)
            log_sql(text.strip() + ';', 'sql')
            return result
        except Exception as e:
            log_sql(text.strip() + ';\n-- ОШИБКА: ' + str(e).split('\n')[0], 'error')
            raise


# Соединение, которое записывает COMMIT и ROLLBACK
class LogConnection(psycopg2.extensions.connection):
    def commit(self):
        super().commit()
        log_sql('COMMIT;', 'commit')

    def rollback(self):
        super().rollback()
        log_sql('ROLLBACK;', 'rollback')


# Подключение к базе (log=True — команды попадают в журнал)
def get_conn(log=True):
    factory = LogConnection if log else psycopg2.extensions.connection
    if DATABASE_URL:
        conn = psycopg2.connect(DATABASE_URL, connection_factory=factory)
    else:
        conn = psycopg2.connect(dbname=DB_NAME, user=DB_USER, password=DB_PASSWORD,
                                host=DB_HOST, port=DB_PORT, connection_factory=factory)
    if log:
        conn.cursor_factory = LogCursor
    return conn


# Выполнить SELECT и вернуть все строки
def query(sql, params=None):
    conn = get_conn(log=False)
    cur = conn.cursor()
    cur.execute(sql, params)
    rows = cur.fetchall()
    conn.close()
    return rows


# Текст ошибки из триггера (RAISE EXCEPTION) или из CHECK/FK
def error_text(e):
    if hasattr(e, 'diag') and e.diag.message_primary:
        # Понятные сообщения для ограничений без триггера
        if e.diag.constraint_name == 'fk_order_address':
            return 'Адрес не принадлежит выбранному клиенту (составной FK fk_order_address)'
        if e.diag.constraint_name == 'reviews_order_id_key':
            return 'На этот заказ отзыв уже оставлен (UNIQUE order_id)'
        return e.diag.message_primary
    return str(e)


# Фото с Unsplash (картинки грузит браузер из интернета)
def unsplash(photo_id):
    return 'https://unsplash.com/photos/%s/download?w=600&q=70' % photo_id

# Запасная картинка по ключевому слову (если Unsplash не загрузился)
def backup(word, n=1):
    return 'https://loremflickr.com/600/400/%s,food?lock=%s' % (word, n)

FALLBACK_PHOTO = backup('food')

# Фото ресторанов: {restaurant_id: url}
RESTAURANT_PHOTOS = {
    1: ('aseI9y_OCHs', 'plov'),       # Дастархан
    2: ('zTxiTnTag78', 'pizza'),      # Bella Pasta
    3: ('B0CqUD3VaTE', 'sushi'),      # Сакура Роллс
    4: ('tsB97NwNX28', 'burger'),     # Бургер Хаус
    5: ('ounjBTyK6VY', 'salad'),      # Green Bowl
    6: ('o2X_p2cF9VY', 'croissant'),  # Пекарня Батон
}

# Фото блюд по слову в названии: {слово: (id фото Unsplash, слово для запасной картинки)}
DISH_PHOTOS = {
    'плов': ('aseI9y_OCHs', 'plov'),
    'бешбармак': ('aseI9y_OCHs', 'noodles'),
    'паста': ('fDLBn8X_IlU', 'pasta'),
    'вок': ('t8hTmte4O_g', 'noodles'),
    'пицца': ('zTxiTnTag78', 'pizza'),
    'ролл': ('B0CqUD3VaTE', 'sushi'),
    'бургер': ('PxJ9zkM2wdA', 'burger'),
    'фри': ('nXjvUlE8418', 'fries'),
    'крылышки': ('IxbjF0uuHh0', 'chicken'),
    'боул': ('ounjBTyK6VY', 'bowl'),
    'салат': ('SeZ8cy21ilw', 'salad'),
    'суп': ('OPeL-54iYOU', 'soup'),
    'сорпа': ('OPeL-54iYOU', 'soup'),
    'минестроне': ('OPeL-54iYOU', 'soup'),
    'круассан': ('o2X_p2cF9VY', 'croissant'),
    'синнабон': ('o2X_p2cF9VY', 'pastry'),
    'баурсаки': ('o2X_p2cF9VY', 'pastry'),
    'тирамису': ('wC-6drpyaGg', 'dessert'),
    'пудинг': ('wC-6drpyaGg', 'dessert'),
    'милкшейк': ('wC-6drpyaGg', 'milkshake'),
    'лимонад': ('YcJGjmS0VeM', 'lemonade'),
    'смузи': ('YcJGjmS0VeM', 'smoothie'),
    'чай': ('YcJGjmS0VeM', 'tea'),
    'кола': ('YcJGjmS0VeM', 'cola'),
    'айран': ('YcJGjmS0VeM', 'drink'),
    'капучино': ('YcJGjmS0VeM', 'coffee'),
}


# Возвращает (основное фото, запасное фото)
def photo_r(rest_id):
    if rest_id in RESTAURANT_PHOTOS:
        pid, word = RESTAURANT_PHOTOS[rest_id]
        return unsplash(pid), backup(word, rest_id)
    return FALLBACK_PHOTO, FALLBACK_PHOTO


def photo_d(dish_id, dish_name):
    name = dish_name.lower()
    for word, (pid, eng_word) in DISH_PHOTOS.items():
        if word in name:
            return unsplash(pid), backup(eng_word, dish_id)
    return FALLBACK_PHOTO, FALLBACK_PHOTO


# Функции доступны во всех шаблонах
@app.context_processor
def photos():
    return dict(photo_r=photo_r, photo_d=photo_d, fallback=FALLBACK_PHOTO)


# ===== КЛИЕНТСКАЯ ЧАСТЬ =====

# Главная: список ресторанов
@app.route('/')
def index():
    restaurants = query("""SELECT r.restaurant_id, r.name, r.address, r.is_open,
                                  COALESCE(r.rating::text, '—'), COUNT(d.dish_id)
                           FROM restaurants r LEFT JOIN dishes d ON d.restaurant_id = r.restaurant_id
                           GROUP BY r.restaurant_id ORDER BY r.restaurant_id""")
    return render_template('client.html', restaurants=restaurants)


# Меню ресторана + форма заказа
@app.route('/restaurant/<int:rest_id>')
def restaurant(rest_id):
    rows = query("SELECT restaurant_id, name, address, is_open FROM restaurants WHERE restaurant_id = %s",
                 (rest_id,))
    if not rows:
        return 'Ресторан не найден', 404
    dishes = query("""SELECT dish_id, name, description, price FROM dishes
                      WHERE restaurant_id = %s AND is_available ORDER BY dish_id""", (rest_id,))
    clients = query("SELECT client_id, name FROM clients ORDER BY name")
    addresses = query("""SELECT a.address_id, c.name, a.street, a.label
                         FROM client_addresses a JOIN clients c ON c.client_id = a.client_id
                         WHERE a.is_active ORDER BY c.name, a.address_id""")
    return render_template('menu.html', rest=rows[0], dishes=dishes,
                           clients=clients, addresses=addresses)


# Заказы одного клиента
@app.route('/my-orders')
def my_orders():
    clients = query("SELECT client_id, name FROM clients ORDER BY name")
    client_id = request.args.get('client_id', type=int) or clients[0][0]
    orders = query("""SELECT o.order_id, r.name, o.status, o.total_amount, o.created_at
                      FROM orders o JOIN restaurants r ON r.restaurant_id = o.restaurant_id
                      WHERE o.client_id = %s ORDER BY o.order_id DESC""", (client_id,))
    return render_template('my_orders.html', clients=clients, client_id=client_id, orders=orders)


# Оформить заказ: INSERT orders + INSERT order_items в ОДНОЙ транзакции
@app.route('/order/create', methods=['POST'])
def create_order():
    f = request.form
    conn = get_conn()
    try:
        cur = conn.cursor()
        # Шапка заказа (сумму посчитают триггеры)
        cur.execute("""INSERT INTO orders (client_id, restaurant_id, address_id, comment)
                       VALUES (%s, %s, %s, %s) RETURNING order_id""",
                    (f['client_id'], f['restaurant_id'], f['address_id'], f.get('comment') or None))
        order_id = cur.fetchone()[0]
        # Позиции: поля qty_<dish_id> с количеством > 0; цену подставит триггер
        count = 0
        for key, value in f.items():
            if key.startswith('qty_') and value and int(value) > 0:
                cur.execute("""INSERT INTO order_items (order_id, dish_id, quantity, price_at_order)
                               VALUES (%s, %s, %s, 1)""", (order_id, key[4:], value))
                count += 1
        if count == 0:
            raise Exception('Выберите хотя бы одно блюдо')
        conn.commit()
        flash('Заказ № %s оформлен (COMMIT), позиций: %s' % (order_id, count), 'ok')
        return redirect(url_for('my_orders', client_id=f['client_id']))
    except Exception as e:
        conn.rollback()
        flash('Ошибка, ROLLBACK: ' + error_text(e), 'err')
        return redirect(url_for('restaurant', rest_id=f['restaurant_id']))
    finally:
        conn.close()


# ===== АДМИН-ПАНЕЛЬ =====

@app.route('/admin')
def admin():
    couriers = query("SELECT courier_id, name, is_on_shift FROM couriers ORDER BY courier_id")
    orders = query("""SELECT o.order_id, c.name, r.name, o.status, o.total_amount,
                             COALESCE(k.name, '—'), o.created_at
                      FROM orders o
                      JOIN clients c ON c.client_id = o.client_id
                      JOIN restaurants r ON r.restaurant_id = o.restaurant_id
                      LEFT JOIN couriers k ON k.courier_id = o.courier_id
                      ORDER BY o.order_id DESC LIMIT 15""")
    total = query("SELECT COUNT(*) FROM orders")[0][0]
    return render_template('admin.html', couriers=couriers, orders=orders,
                           total=total, statuses=STATUSES, log=SQL_LOG[:12])


# ===== SQL: журнал команд + консоль для SELECT =====
@app.route('/sql', methods=['GET', 'POST'])
def sql_page():
    text = request.form.get('sql', 'SELECT * FROM orders ORDER BY order_id DESC LIMIT 10')
    columns, rows, error = [], [], None
    if request.method == 'POST':
        conn = get_conn()
        try:
            # Консоль только для чтения: изменить данные отсюда нельзя
            conn.set_session(readonly=True)
            cur = conn.cursor()
            cur.execute(text)
            if cur.description:
                columns = [d[0] for d in cur.description]
                rows = cur.fetchmany(200)
            conn.commit()
        except Exception as e:
            conn.rollback()
            error = str(e).split('\n')[0]
        finally:
            conn.close()
    return render_template('sql.html', log=SQL_LOG, text=text, columns=columns,
                           rows=rows, error=error)


# Общая функция: выполнить одну команду изменения в транзакции
def run_write(sql, params, ok_message):
    conn = get_conn()
    try:
        cur = conn.cursor()
        cur.execute(sql, params)
        if cur.rowcount == 0:
            raise Exception('Заказ не найден')
        conn.commit()
        flash(ok_message, 'ok')
    except Exception as e:
        conn.rollback()
        flash('Ошибка, ROLLBACK: ' + error_text(e), 'err')
    finally:
        conn.close()
    return redirect(url_for('admin'))


# Сменить статус (триггер проверяет допустимость перехода)
@app.route('/order/status', methods=['POST'])
def change_status():
    oid, st = request.form['order_id'], request.form['status']
    return run_write("UPDATE orders SET status = %s WHERE order_id = %s", (st, oid),
                     'Статус заказа № %s изменён на "%s" (COMMIT)' % (oid, st))


# Назначить курьера (триггер проверяет смену и занятость курьера)
@app.route('/order/courier', methods=['POST'])
def assign_courier():
    oid, cid = request.form['order_id'], request.form['courier_id']
    return run_write("UPDATE orders SET courier_id = %s WHERE order_id = %s", (cid, oid),
                     'Курьер № %s назначен на заказ № %s (COMMIT)' % (cid, oid))


# Отменить заказ (возможно только из created / accepted)
@app.route('/order/cancel', methods=['POST'])
def cancel_order():
    oid = request.form['order_id']
    return run_write("UPDATE orders SET status = 'cancelled' WHERE order_id = %s", (oid,),
                     'Заказ № %s отменён (COMMIT)' % oid)


# Оставить отзыв (триггер пропустит только доставленный заказ)
@app.route('/review', methods=['POST'])
def add_review():
    f = request.form
    return run_write("""INSERT INTO reviews (order_id, restaurant_rating, courier_rating, comment)
                        VALUES (%s, %s, %s, %s)""",
                     (f['order_id'], f['restaurant_rating'], f.get('courier_rating') or None,
                      f.get('comment') or None),
                     'Отзыв на заказ № %s сохранён (COMMIT), рейтинг ресторана пересчитан' % f['order_id'])


# Демо ROLLBACK: заказ в ресторане 1 + блюдо другого ресторана -> ошибка -> откат
@app.route('/demo/rollback', methods=['POST'])
def demo_rollback():
    before = query("SELECT COUNT(*) FROM orders")[0][0]
    conn = get_conn()
    step = ''
    try:
        cur = conn.cursor()
        # Берём клиента с адресом и открытый ресторан
        cur.execute("SELECT address_id, client_id FROM client_addresses ORDER BY address_id LIMIT 1")
        addr, client = cur.fetchone()
        cur.execute("SELECT restaurant_id FROM restaurants WHERE is_open ORDER BY restaurant_id LIMIT 1")
        rest = cur.fetchone()[0]
        # Шаг 1: заказ вставляется успешно (пока внутри транзакции)
        cur.execute("""INSERT INTO orders (client_id, restaurant_id, address_id, comment)
                       VALUES (%s, %s, %s, 'демо ROLLBACK') RETURNING order_id""", (client, rest, addr))
        new_id = cur.fetchone()[0]
        step = 'Шаг 1: заказ № %s вставлен (внутри транзакции). ' % new_id
        # Шаг 2: блюдо ДРУГОГО ресторана -> триггер trg_check_order_item выдаст ошибку
        cur.execute("SELECT dish_id FROM dishes WHERE restaurant_id <> %s LIMIT 1", (rest,))
        bad_dish = cur.fetchone()[0]
        cur.execute("""INSERT INTO order_items (order_id, dish_id, quantity, price_at_order)
                       VALUES (%s, %s, 1, 1)""", (new_id, bad_dish))
        conn.commit()
        flash('Неожиданно: ошибки не было', 'err')
    except Exception as e:
        conn.rollback()
        after = query("SELECT COUNT(*) FROM orders")[0][0]
        flash(step + 'Шаг 2: ошибка триггера: ' + error_text(e), 'err')
        flash('Транзакция отменена, заказ не сохранён. Заказов до: %s, после: %s' % (before, after), 'ok')
    finally:
        conn.close()
    return redirect(url_for('admin'))


if __name__ == '__main__':
    app.run(debug=True)
