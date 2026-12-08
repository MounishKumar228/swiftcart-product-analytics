
import os
import mysql.connector

try:
    conn = mysql.connector.connect(
        host=os.getenv("MYSQL_HOST", "localhost"),
        port=int(os.getenv("MYSQL_PORT", "3306")),
        user=os.getenv("MYSQL_USER", "root"),
        password=os.getenv("MYSQL_PASSWORD", ""),
        database="swiftcart_product_analytics"
    )

    if conn.is_connected():
        print("MySQL connection successful!")

        cursor = conn.cursor()
        cursor.execute("SHOW TABLES")

        for table in cursor.fetchall():
            print(table[0])

        cursor.close()
        conn.close()

except mysql.connector.Error as e:
    print("Connection failed:", e)
