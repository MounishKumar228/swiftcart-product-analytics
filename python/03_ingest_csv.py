"""Streaming CSV -> MySQL loader for the historical Kaggle clickstream events.
Run 01_create_schema.sql first, set MYSQL_* environment variables, and install dependencies.
Example: python 03_ingest_csv.py path/to/2019-Oct.csv --chunk-size 50000
"""
import argparse
import csv
import os
from pathlib import Path
import mysql.connector

COLUMNS = ['event_time','event_type','product_id','category_id','category_code','brand','price','user_id','user_session']
SQL = '''INSERT INTO raw_events
(event_time_raw,event_type,product_id,category_id,category_code,brand,price,user_id,user_session,source_file)
VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)'''

def nullable(s):
    return None if s is None or str(s).strip()=='' else s

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('csv_file', type=Path)
    parser.add_argument('--chunk-size', type=int, default=50000)
    parser.add_argument('--skip-rows', type=int, default=0)
    args = parser.parse_args()
    if args.skip_rows < 0:
        parser.error('--skip-rows must be >= 0')
    if args.chunk_size < 1: parser.error('--chunk-size must be >= 1')
    conn = mysql.connector.connect(
        host=os.getenv('MYSQL_HOST','localhost'),
        port=int(os.getenv('MYSQL_PORT','3306')),
        user=os.getenv('MYSQL_USER','root'),
        password=os.getenv('MYSQL_PASSWORD',''),
        database='swiftcart_product_analytics'
    )
    total = args.skip_rows
    try:
        cur=conn.cursor()
        with args.csv_file.open(newline='',encoding='utf-8') as f:
            reader=csv.DictReader(f)
            if not set(COLUMNS).issubset(reader.fieldnames or []):
                raise ValueError('Missing expected columns: '+str(set(COLUMNS)-set(reader.fieldnames or [])))
            batch=[]
            for line,row in enumerate(reader,start=2):
                if line - 2 < args.skip_rows:
                    continue
                try:
                    batch.append((nullable(row['event_time']),nullable(row['event_type']),nullable(row['product_id']),
                                  nullable(row['category_id']),nullable(row['category_code']),nullable(row['brand']),
                                  nullable(row['price']),nullable(row['user_id']),nullable(row['user_session']),
                                  args.csv_file.name))
                    if len(batch)>=args.chunk_size:
                        cur.executemany(SQL,batch); conn.commit(); total+=len(batch); batch.clear()
                        print('Loaded',total,'rows')
                except mysql.connector.Error:
                    conn.rollback()
                    print('Database insert failed near source line',line,'; investigate/retry before continuing')
                    raise
            if batch:
                cur.executemany(SQL,batch); conn.commit(); total+=len(batch)
        print('Successfully loaded:',total,'rows from',args.csv_file.name)
    finally:
        conn.close()

if __name__=='__main__': main()
