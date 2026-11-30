# Простое веб-приложение "Доставка еды" (Flask + PostgreSQL)
from flask import Flask, render_template, request, redirect, url_for, flash, session
from functools import wraps
import re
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
app.secret_key = os.environ.get('SECRET_KEY', 'student-secret-key')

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


# ===== ВХОД ДЛЯ АДМИНА =====
# Пароль берётся из переменной окружения ADMIN_PASSWORD (локально — 'admin')
ADMIN_PASSWORD = os.environ.get('ADMIN_PASSWORD', 'admin')


# Декоратор: пускает на страницу только после входа
def admin_required(func):
    @wraps(func)
    def wrapper(*args, **kwargs):
        if not session.get('admin'):
            flash('Войдите как администратор', 'err')
            return redirect(url_for('login'))
        return func(*args, **kwargs)
    return wrapper


@app.route('/login', methods=['GET', 'POST'])
def login():
    if request.method == 'POST':
        if request.form.get('password') == ADMIN_PASSWORD:
            session['admin'] = True
            flash('Вы вошли как администратор', 'ok')
            return redirect(url_for('admin'))
        flash('Неверный пароль', 'err')
    return render_template('login.html')


@app.route('/logout')
def logout():
    session.pop('admin', None)
    flash('Вы вышли из админ-панели', 'ok')
    return redirect(url_for('index'))


# ===== КЛИЕНТСКАЯ ЧАСТЬ =====

# Русские названия статусов и шаги для страницы отслеживания
STATUS_RU = {'created': 'Создан', 'accepted': 'Принят', 'cooking': 'Готовится', 'ready': 'Готов',
             'in_delivery': 'В пути', 'delivered': 'Доставлен', 'cancelled': 'Отменён'}
STEPS = ['created', 'accepted', 'cooking', 'ready', 'in_delivery', 'delivered']


# ----- Корзина в сессии: {'dish_id': количество}, плюс id ресторана -----
def get_cart():
    return session.get('cart', {})


# Корзина с названиями и ценами из базы: (ресторан, позиции, сумма)
def cart_details():
    cart = get_cart()
    if not cart:
        return None, [], 0
    rows = query("""SELECT dish_id, name, price FROM dishes
                    WHERE dish_id = ANY(%s) ORDER BY dish_id""", ([int(k) for k in cart],))
    items, total = [], 0
    for dish_id, name, price in rows:
        qty = cart[str(dish_id)]
        items.append({'id': dish_id, 'name': name, 'price': price, 'qty': qty, 'sum': price * qty})
        total += price * qty
    rest = query("SELECT restaurant_id, name FROM restaurants WHERE restaurant_id = %s",
                 (session.get('cart_rest'),))
    return (rest[0] if rest else None), items, total


# Число блюд в корзине — для значка в шапке
@app.context_processor
def cart_badge():
    return dict(cart_count=sum(get_cart().values()), status_ru=STATUS_RU)


# Вернуться туда, откуда нажали кнопку
def back():
    return redirect(request.form.get('next') or url_for('index'))


@app.route('/cart/add', methods=['POST'])
def cart_add():
    dish_id = request.form['dish_id']
    rows = query("SELECT restaurant_id FROM dishes WHERE dish_id = %s AND is_available", (dish_id,))
    if not rows:
        flash('Блюдо не найдено или недоступно', 'err')
        return back()
    rest_id = rows[0][0]
    cart = get_cart()
    # В корзине блюда другого ресторана: спрашиваем, очистить ли корзину
    if cart and session.get('cart_rest') != rest_id:
        if request.form.get('replace') != '1':
            return redirect(url_for('restaurant', rest_id=rest_id, conflict=dish_id))
        cart = {}
        flash('Корзина очищена: в одном заказе — блюда только одного ресторана', 'ok')
    cart[dish_id] = cart.get(dish_id, 0) + 1
    session['cart'] = cart
    session['cart_rest'] = rest_id
    return back()


@app.route('/cart/minus', methods=['POST'])
def cart_minus():
    dish_id = request.form['dish_id']
    cart = get_cart()
    if dish_id in cart:
        cart[dish_id] -= 1
        if cart[dish_id] <= 0:
            del cart[dish_id]
    session['cart'] = cart
    return back()


@app.route('/cart/clear', methods=['POST'])
def cart_clear():
    session.pop('cart', None)
    session.pop('cart_rest', None)
    return back()


# Главная: список ресторанов
@app.route('/')
def index():
    restaurants = query("""SELECT r.restaurant_id, r.name, r.address, r.is_open,
                                  COALESCE(r.rating::text, '—'), COUNT(d.dish_id)
                           FROM restaurants r LEFT JOIN dishes d ON d.restaurant_id = r.restaurant_id
                           GROUP BY r.restaurant_id ORDER BY r.restaurant_id""")
    return render_template('client.html', restaurants=restaurants)


# Меню ресторана + корзина справа
@app.route('/restaurant/<int:rest_id>')
def restaurant(rest_id):
    rows = query("SELECT restaurant_id, name, address, is_open FROM restaurants WHERE restaurant_id = %s",
                 (rest_id,))
    if not rows:
        return 'Ресторан не найден', 404
    dishes = query("""SELECT dish_id, name, description, price FROM dishes
                      WHERE restaurant_id = %s AND is_available ORDER BY dish_id""", (rest_id,))
    cart_rest, items, total = cart_details()
    # conflict — блюдо из другого ресторана, которое хотели добавить
    conflict = request.args.get('conflict', type=int)
    return render_template('menu.html', rest=rows[0], dishes=dishes, cart=get_cart(),
                           cart_rest=cart_rest, items=items, total=total, conflict=conflict)


# Телефон: убираем пробелы/скобки, 8XXXXXXXXXX -> +7XXXXXXXXXX
def clean_phone(text):
    phone = re.sub(r'[\s\-()]', '', text or '')
    if re.fullmatch(r'8\d{10}', phone):
        phone = '+7' + phone[1:]
    return phone


# Оформление заказа: клиент + адрес + заказ + позиции в ОДНОЙ транзакции
@app.route('/checkout', methods=['GET', 'POST'])
def checkout():
    cart_rest, items, total = cart_details()
    if not items:
        flash('Корзина пуста — добавьте блюда из меню', 'err')
        return redirect(url_for('index'))
    f = request.form
    if request.method == 'GET':
        return render_template('checkout.html', rest=cart_rest, items=items, total=total,
                               form={'phone': session.get('phone', '')})

    name = f.get('name', '').strip()
    phone = clean_phone(f.get('phone'))
    street = f.get('street', '').strip()
    apartment = f.get('apartment', '').strip()
    # Проверка до обращения к базе
    error = None
    if not name:
        error = 'Введите имя'
    elif not re.fullmatch(r'\+7\d{10}', phone):
        error = 'Телефон должен быть в формате +7XXXXXXXXXX'
    elif not street:
        error = 'Введите адрес: улица и дом'
    if error:
        flash(error, 'err')
        return render_template('checkout.html', rest=cart_rest, items=items, total=total, form=f), 400

    conn = get_conn()
    try:
        cur = conn.cursor()
        # 1. Ищем клиента по телефону, иначе создаём
        cur.execute("SELECT client_id FROM clients WHERE phone = %s", (phone,))
        row = cur.fetchone()
        if row:
            client_id = row[0]
        else:
            cur.execute("""INSERT INTO clients (name, phone, email) VALUES (%s, %s, %s)
                           RETURNING client_id""", (name, phone, phone[1:] + '@client.kz'))
            client_id = cur.fetchone()[0]
        # 2. Такой же адрес уже есть — берём его, иначе добавляем новый
        cur.execute("""SELECT address_id FROM client_addresses
                       WHERE client_id = %s AND street = %s AND COALESCE(apartment, '') = %s AND is_active
                       LIMIT 1""", (client_id, street, apartment))
        row = cur.fetchone()
        if row:
            address_id = row[0]
        else:
            cur.execute("""INSERT INTO client_addresses (client_id, street, apartment)
                           VALUES (%s, %s, %s) RETURNING address_id""",
                        (client_id, street, apartment or None))
            address_id = cur.fetchone()[0]
        # 3. Шапка заказа (сумму посчитают триггеры)
        cur.execute("""INSERT INTO orders (client_id, restaurant_id, address_id, comment)
                       VALUES (%s, %s, %s, %s) RETURNING order_id""",
                    (client_id, cart_rest[0], address_id, f.get('comment') or None))
        order_id = cur.fetchone()[0]
        # 4. Позиции из корзины; цену подставит триггер
        for it in items:
            cur.execute("""INSERT INTO order_items (order_id, dish_id, quantity, price_at_order)
                           VALUES (%s, %s, %s, 1)""", (order_id, it['id'], it['qty']))
        conn.commit()
    except Exception as e:
        conn.rollback()
        flash('Ошибка, ROLLBACK: ' + error_text(e), 'err')
        return render_template('checkout.html', rest=cart_rest, items=items, total=total, form=f), 400
    finally:
        conn.close()
    # Запоминаем покупателя в сессии и очищаем корзину
    session['phone'] = phone
    session['client_id'] = client_id
    session.pop('cart', None)
    session.pop('cart_rest', None)
    flash('Заказ № %s оформлен (COMMIT)' % order_id, 'ok')
    return redirect(url_for('order_page', order_id=order_id))


# Отслеживание заказа
@app.route('/order/<int:order_id>')
def order_page(order_id):
    rows = query("""SELECT o.order_id, o.client_id, r.name, o.status, o.total_amount, o.created_at,
                           a.street, a.apartment, o.comment, COALESCE(k.name, '')
                    FROM orders o
                    JOIN restaurants r ON r.restaurant_id = o.restaurant_id
                    JOIN client_addresses a ON a.address_id = o.address_id
                    LEFT JOIN couriers k ON k.courier_id = o.courier_id
                    WHERE o.order_id = %s""", (order_id,))
    # Свой заказ видит только покупатель (или админ)
    if not rows or (rows[0][1] != session.get('client_id') and not session.get('admin')):
        flash('Заказ не найден. Введите телефон, чтобы увидеть свои заказы', 'err')
        return redirect(url_for('my_orders'))
    items = query("""SELECT d.name, i.quantity, i.price_at_order, i.quantity * i.price_at_order
                     FROM order_items i JOIN dishes d ON d.dish_id = i.dish_id
                     WHERE i.order_id = %s ORDER BY d.name""", (order_id,))
    order = rows[0]
    step = STEPS.index(order[3]) if order[3] in STEPS else -1
    return render_template('order.html', o=order, items=items, steps=STEPS, step=step)


# История заказов покупателя (по телефону из сессии)
@app.route('/my-orders', methods=['GET', 'POST'])
def my_orders():
    if request.method == 'POST':
        phone = clean_phone(request.form.get('phone'))
        rows = query("SELECT client_id FROM clients WHERE phone = %s", (phone,))
        if not rows:
            flash('Заказов с номером %s не найдено' % phone, 'err')
            return redirect(url_for('my_orders'))
        session['phone'] = phone
        session['client_id'] = rows[0][0]
        return redirect(url_for('my_orders'))
    if not session.get('client_id'):
        return render_template('my_orders.html', orders=None)
    orders = query("""SELECT o.order_id, r.name, o.status, o.total_amount, o.created_at,
                             (SELECT SUM(quantity) FROM order_items i WHERE i.order_id = o.order_id)
                      FROM orders o JOIN restaurants r ON r.restaurant_id = o.restaurant_id
                      WHERE o.client_id = %s ORDER BY o.order_id DESC""", (session['client_id'],))
    return render_template('my_orders.html', orders=orders)


# Забыть телефон (другой покупатель на этом компьютере)
@app.route('/my-orders/forget')
def forget_phone():
    session.pop('phone', None)
    session.pop('client_id', None)
    return redirect(url_for('my_orders'))


# ===== АДМИН-ПАНЕЛЬ =====

@app.route('/admin')
@admin_required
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


# ===== ТАБЛИЦЫ БАЗЫ: список таблиц и их записи (как в pgAdmin, только проще) =====
@app.route('/tables')
@app.route('/tables/<name>')
@admin_required
def tables_page(name=None):
    # Все таблицы схемы public с количеством строк
    names = [r[0] for r in query("""SELECT table_name FROM information_schema.tables
                                  WHERE table_schema = 'public' AND table_type = 'BASE TABLE'
                                  ORDER BY table_name""")]
    tables = [(t, query('SELECT COUNT(*) FROM "%s"' % t)[0][0]) for t in names]
    columns, rows, struct = [], [], []
    if name in names:
        # Структура таблицы: столбцы и типы
        struct = query("""SELECT column_name, data_type, is_nullable, column_default
                          FROM information_schema.columns
                          WHERE table_schema = 'public' AND table_name = %s
                          ORDER BY ordinal_position""", (name,))
        columns = [c[0] for c in struct]
        # Записи таблицы (последние 200)
        rows = query('SELECT * FROM "%s" ORDER BY 1 DESC LIMIT 200' % name)
    return render_template('tables.html', tables=tables, name=name if name in names else None,
                           columns=columns, rows=rows, struct=struct)


# ===== SQL: журнал команд + консоль для SELECT =====
@app.route('/sql', methods=['GET', 'POST'])
@admin_required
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
@admin_required
def change_status():
    oid, st = request.form['order_id'], request.form['status']
    return run_write("UPDATE orders SET status = %s WHERE order_id = %s", (st, oid),
                     'Статус заказа № %s изменён на "%s" (COMMIT)' % (oid, st))


# Назначить курьера (триггер проверяет смену и занятость курьера)
@app.route('/order/courier', methods=['POST'])
@admin_required
def assign_courier():
    oid, cid = request.form['order_id'], request.form['courier_id']
    return run_write("UPDATE orders SET courier_id = %s WHERE order_id = %s", (cid, oid),
                     'Курьер № %s назначен на заказ № %s (COMMIT)' % (cid, oid))


# Отменить заказ (возможно только из created / accepted)
@app.route('/order/cancel', methods=['POST'])
@admin_required
def cancel_order():
    oid = request.form['order_id']
    return run_write("UPDATE orders SET status = 'cancelled' WHERE order_id = %s", (oid,),
                     'Заказ № %s отменён (COMMIT)' % oid)


# Оставить отзыв (триггер пропустит только доставленный заказ)
@app.route('/review', methods=['POST'])
@admin_required
def add_review():
    f = request.form
    return run_write("""INSERT INTO reviews (order_id, restaurant_rating, courier_rating, comment)
                        VALUES (%s, %s, %s, %s)""",
                     (f['order_id'], f['restaurant_rating'], f.get('courier_rating') or None,
                      f.get('comment') or None),
                     'Отзыв на заказ № %s сохранён (COMMIT), рейтинг ресторана пересчитан' % f['order_id'])


# Демо ROLLBACK: заказ в ресторане 1 + блюдо другого ресторана -> ошибка -> откат
@app.route('/demo/rollback', methods=['POST'])
@admin_required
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
