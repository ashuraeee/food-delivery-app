# Заливает таблицы, триггеры и данные в базу, если таблиц ещё нет (для хостинга)
import os
import psycopg2

conn = psycopg2.connect(os.environ['DATABASE_URL'])
cur = conn.cursor()
cur.execute("SELECT to_regclass('public.orders')")
if cur.fetchone()[0] is None:
    for name in ['schema.sql', 'triggers.sql', 'data.sql']:
        with open(name, encoding='utf-8') as f:
            cur.execute(f.read())
        print('Загружен', name)
    conn.commit()
else:
    print('Таблицы уже есть, пропускаю')
conn.close()
