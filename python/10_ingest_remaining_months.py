
import os
import csv
import hashlib
import time
import getpass

from pathlib import Path
from decimal import Decimal

import mysql.connector


# ==========================================
# 1. CONFIGURATION
# ==========================================

DATA_DIR = Path(
    r"C:\Users\nagar\OneDrive\Desktop"
    r"\zepto_product_analytics_starter\data"
)

FILES = [
    "2019-Nov.csv",
    "2019-Dec.csv",
    "2020-Jan.csv",
    "2020-Feb.csv"
]

BATCH_SIZE = 10000

EXPECTED_COLUMNS = [
    "event_time",
    "event_type",
    "product_id",
    "category_id",
    "category_code",
    "brand",
    "price",
    "user_id",
    "user_session"
]

DB_CONFIG = {
    "host": os.getenv("MYSQL_HOST", "localhost"),
    "port": int(os.getenv("MYSQL_PORT", "3306")),
    "user": os.getenv("MYSQL_USER", "root"),
    "password": (
        os.getenv("MYSQL_PASSWORD")
        or getpass.getpass("Enter MySQL password: ")
    ),
    "database": "swiftcart_product_analytics",
    "autocommit": False
}

INSERT_SQL = """
INSERT INTO raw_events (
    event_time_raw,
    event_type,
    product_id,
    category_id,
    category_code,
    brand,
    price,
    user_id,
    user_session,
    source_file
)
VALUES (
    %s, %s, %s, %s, %s,
    %s, %s, %s, %s, %s
)
"""


# ==========================================
# 2. DATA CONVERSION FUNCTIONS
# ==========================================

def nullable_text(value):

    if value is None or value == "":
        return None

    return value


def nullable_int(value):

    if value is None or value.strip() == "":
        return None

    return int(value)


def nullable_decimal(value):

    if value is None or value.strip() == "":
        return None

    return Decimal(value)


def transform_row(row, source_file):

    if None in row or any(
        row[column] is None
        for column in EXPECTED_COLUMNS
    ):
        raise ValueError("Malformed CSV record")

    return (
        nullable_text(row["event_time"]),
        nullable_text(row["event_type"]),
        nullable_int(row["product_id"]),
        nullable_int(row["category_id"]),
        nullable_text(row["category_code"]),
        nullable_text(row["brand"]),
        nullable_decimal(row["price"]),
        nullable_int(row["user_id"]),
        nullable_text(row["user_session"]),
        source_file
    )


# ==========================================
# 3. FILE VALIDATION
# ==========================================

def calculate_sha256(file_path):

    sha256 = hashlib.sha256()

    with open(file_path, "rb") as file:

        while True:

            chunk = file.read(1024 * 1024)

            if not chunk:
                break

            sha256.update(chunk)

    return sha256.hexdigest()


def count_csv_rows(file_path):

    with open(
        file_path,
        "r",
        encoding="utf-8-sig",
        newline=""
    ) as file:

        reader = csv.DictReader(file, strict=True)

        if reader.fieldnames != EXPECTED_COLUMNS:

            raise ValueError(
                f"Unexpected CSV columns: "
                f"{reader.fieldnames}"
            )

        return sum(1 for _ in reader)


# ==========================================
# 4. DATABASE HELPERS
# ==========================================

def get_database_row_count(cursor, source_file):

    cursor.execute(
        """
        SELECT COUNT(*)
        FROM raw_events
        WHERE source_file = %s
        """,
        (source_file,)
    )

    return cursor.fetchone()[0]


def get_audit_record(cursor, source_file):

    cursor.execute(
        """
        SELECT
            file_sha256,
            expected_rows,
            loaded_rows,
            status
        FROM ingestion_audit
        WHERE source_file = %s
        """,
        (source_file,)
    )

    return cursor.fetchone()


# ==========================================
# 5. TRANSACTIONAL BATCH INSERT
# ==========================================

def insert_batch(
    connection,
    cursor,
    batch,
    source_file,
    loaded_rows
):

    new_loaded_rows = loaded_rows + len(batch)

    try:

        cursor.executemany(
            INSERT_SQL,
            batch
        )

        cursor.execute(
            """
            UPDATE ingestion_audit
            SET
                loaded_rows = %s,
                status = 'IN_PROGRESS',
                error_message = NULL
            WHERE source_file = %s
            """,
            (
                new_loaded_rows,
                source_file
            )
        )

        connection.commit()

        return new_loaded_rows

    except Exception:

        connection.rollback()

        raise


# ==========================================
# 6. INGEST A SINGLE FILE
# ==========================================

def ingest_file(connection, cursor, file_name):

    file_path = DATA_DIR / file_name

    print("\n" + "=" * 60)
    print(f"Processing: {file_name}")
    print("=" * 60)

    if not file_path.is_file():

        raise FileNotFoundError(
            f"File not found: {file_path}"
        )

    start_time = time.time()

    print("Calculating file fingerprint...")

    file_hash = calculate_sha256(file_path)

    print("Counting CSV records...")

    expected_rows = count_csv_rows(file_path)

    print(f"Expected rows: {expected_rows:,}")

    audit_record = get_audit_record(
        cursor,
        file_name
    )

    database_rows = get_database_row_count(
        cursor,
        file_name
    )

    # --------------------------------------
    # Check existing ingestion checkpoint
    # --------------------------------------

    if audit_record is not None:

        (
            stored_hash,
            stored_expected_rows,
            loaded_rows,
            status
        ) = audit_record

        if stored_hash != file_hash:

            raise ValueError(
                "Source file has changed since "
                "the previous ingestion."
            )

        if stored_expected_rows != expected_rows:

            raise ValueError(
                "CSV row count does not match "
                "the stored checkpoint."
            )

        if database_rows != loaded_rows:

            raise ValueError(
                f"Checkpoint mismatch: "
                f"database={database_rows:,}, "
                f"audit={loaded_rows:,}"
            )

        if loaded_rows > expected_rows:

            raise ValueError(
                "Checkpoint exceeds CSV row count."
            )

        if status == "COMPLETED":

            if loaded_rows != expected_rows:

                raise ValueError(
                    "Invalid completed checkpoint."
                )

            print("Already completed. Skipping.")

            connection.commit()

            return

        print(
            f"Resuming from row "
            f"{loaded_rows + 1:,}"
        )

    else:

        # Do not automatically adopt records
        # loaded by another ingestion script.

        if database_rows > 0:

            raise ValueError(
                f"{file_name} already contains "
                f"{database_rows:,} database rows "
                "without an ingestion checkpoint."
            )

        loaded_rows = 0

        cursor.execute(
            """
            INSERT INTO ingestion_audit (
                source_file,
                file_sha256,
                expected_rows,
                loaded_rows,
                status,
                started_at
            )
            VALUES (
                %s, %s, %s, 0,
                'IN_PROGRESS', NOW()
            )
            """,
            (
                file_name,
                file_hash,
                expected_rows
            )
        )

        connection.commit()

    # --------------------------------------
    # Start or resume ingestion
    # --------------------------------------

    cursor.execute(
        """
        UPDATE ingestion_audit
        SET
            status = 'IN_PROGRESS',
            error_message = NULL
        WHERE source_file = %s
        """,
        (file_name,)
    )

    connection.commit()

    batch = []

    resume_from = loaded_rows

    try:

        with open(
            file_path,
            "r",
            encoding="utf-8-sig",
            newline=""
        ) as file:

            reader = csv.DictReader(
                file,
                strict=True
            )

            if reader.fieldnames != EXPECTED_COLUMNS:

                raise ValueError(
                    "Unexpected CSV columns."
                )

            for row_number, row in enumerate(
                reader,
                start=1
            ):

                if row_number <= resume_from:
                    continue

                try:

                    batch.append(
                        transform_row(
                            row,
                            file_name
                        )
                    )

                except Exception as error:

                    raise ValueError(
                        f"Invalid CSV record "
                        f"{row_number}: {error}"
                    ) from error

                if len(batch) >= BATCH_SIZE:

                    loaded_rows = insert_batch(
                        connection,
                        cursor,
                        batch,
                        file_name,
                        loaded_rows
                    )

                    batch.clear()

                    progress = (
                        loaded_rows /
                        max(expected_rows, 1)
                    ) * 100

                    print(
                        f"{file_name}: "
                        f"{loaded_rows:,} / "
                        f"{expected_rows:,} "
                        f"({progress:.2f}%)"
                    )

            if batch:

                loaded_rows = insert_batch(
                    connection,
                    cursor,
                    batch,
                    file_name,
                    loaded_rows
                )

                batch.clear()

        # ----------------------------------
        # Final reconciliation
        # ----------------------------------

        database_rows = get_database_row_count(
            cursor,
            file_name
        )

        if not (
            database_rows
            == loaded_rows
            == expected_rows
        ):

            raise ValueError(
                "Final row-count reconciliation "
                "failed."
            )

        if calculate_sha256(file_path) != file_hash:

            raise ValueError(
                "Source file changed during ingestion."
            )

        cursor.execute(
            """
            UPDATE ingestion_audit
            SET
                status = 'COMPLETED',
                completed_at = NOW(),
                error_message = NULL
            WHERE source_file = %s
            """,
            (file_name,)
        )

        connection.commit()

        elapsed = time.time() - start_time

        print("\nINGESTION COMPLETED")
        print(f"File: {file_name}")
        print(f"CSV rows: {expected_rows:,}")
        print(f"Database rows: {database_rows:,}")
        print(f"Elapsed: {elapsed / 60:.2f} minutes")

    except (Exception, KeyboardInterrupt) as error:

        connection.rollback()

        try:

            cursor.execute(
                """
                UPDATE ingestion_audit
                SET
                    status = 'FAILED',
                    error_message = %s
                WHERE source_file = %s
                """,
                (
                    str(error)[:2000],
                    file_name
                )
            )

            connection.commit()

        except Exception:

            connection.rollback()

        print(f"\nIngestion stopped: {error}")

        raise


# ==========================================
# 7. MAIN EXECUTION
# ==========================================

def main():

    connection = None
    cursor = None
    lock_acquired = False

    try:

        connection = mysql.connector.connect(
            **DB_CONFIG
        )

        cursor = connection.cursor()

        # Prevent two copies of this script
        # from loading files simultaneously.

        cursor.execute(
            """
            SELECT GET_LOCK(
                'swiftcart_multi_month_ingestion',
                0
            )
            """
        )

        lock_acquired = (
            cursor.fetchone()[0] == 1
        )

        if not lock_acquired:

            raise RuntimeError(
                "Another ingestion process is running."
            )

        print("Connected to MySQL successfully.")

        for file_name in FILES:

            ingest_file(
                connection,
                cursor,
                file_name
            )

        print("\n" + "=" * 60)
        print("ALL REMAINING FILES COMPLETED")
        print("=" * 60)

    except KeyboardInterrupt:

        print(
            "\nStopped by user. "
            "Run the script again to resume."
        )

    except Exception as error:

        print(f"\nERROR: {error}")

        raise

    finally:

        if cursor is not None:

            if lock_acquired:

                try:

                    cursor.execute(
                        """
                        SELECT RELEASE_LOCK(
                            'swiftcart_multi_month_ingestion'
                        )
                        """
                    )

                    cursor.fetchone()

                except Exception:

                    pass

            cursor.close()

        if connection is not None:

            connection.close()


if __name__ == "__main__":

    main()
