# Sourced from the commerce root. Only a fresh trial loads fixture data.
install_commerce_schema() {
    schema_database=$1
    shift
    for ddl in native/sql/*.sql native/admin/*/*.sql "$@" native/grants.sql native/worker/*.sql native/payments/*.sql native/workflow/store.sql native/workflow/compensate.sql; do
        case "$ddl" in
            native/admin/p13_inventory/*|native/admin/p19_workflow/*) ;;
            native/admin/p[0-9][0-9]_*) continue ;;
        esac
        psql -Xq -v ON_ERROR_STOP=1 -d "$schema_database" -f "$ddl" || return 1
    done
}
