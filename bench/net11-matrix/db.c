#include <sqlite3.h>
#include <pthread.h>
#include <stdlib.h>
#include <stdint.h>

// One serialized connection per server. The runner creates a disposable DB.
uint64_t increment(void) {
    static sqlite3 *db;
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    pthread_mutex_lock(&lock);
    uint64_t value = 0;
    sqlite3_stmt *stmt = NULL;
    if (!db && (!getenv("MATRIX_DB") || sqlite3_open_v2(getenv("MATRIX_DB"), &db, SQLITE_OPEN_READWRITE, NULL)))
        goto done;
    if (sqlite3_exec(db, "BEGIN IMMEDIATE; UPDATE counter SET n=n+1;", NULL, NULL, NULL) == SQLITE_OK &&
        sqlite3_prepare_v2(db, "SELECT n FROM counter", -1, &stmt, NULL) == SQLITE_OK &&
        sqlite3_step(stmt) == SQLITE_ROW)
        value = sqlite3_column_int64(stmt, 0);
    sqlite3_finalize(stmt);
    if (!value || sqlite3_exec(db, "COMMIT", NULL, NULL, NULL) != SQLITE_OK) {
        sqlite3_exec(db, "ROLLBACK", NULL, NULL, NULL);
        value = 0;
    }
done:
    pthread_mutex_unlock(&lock);
    return value;
}
