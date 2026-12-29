DO $$
BEGIN
    IF controls.propose('t', 'c', 'roles', 'src', 'dest', 1, 100, 'USD') IS DISTINCT FROM FALSE THEN
        RAISE EXCEPTION 'A checker without the maker role must be denied when proposing';
    END IF;
    IF controls.propose('t', 'm', 'roles', 'src', 'dest', 1, 100, 'USD') IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'A maker must be able to propose';
    END IF;
    IF controls.approve('t', 'm', 'roles') IS DISTINCT FROM FALSE THEN
        RAISE EXCEPTION 'A maker with both roles must be denied when approving their own proposal';
    END IF;

    UPDATE controls.roles SET can_make = FALSE WHERE tenant = 't' AND actor = 'm';
    IF controls.approve('t', 'c', 'roles') IS DISTINCT FROM FALSE THEN
        RAISE EXCEPTION 'Approval must be denied after the maker role is revoked';
    END IF;
    UPDATE controls.roles SET can_make = TRUE WHERE tenant = 't' AND actor = 'm';
    IF controls.approve('t', 'c', 'roles') IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'A separate checker must be able to approve once the maker role is restored';
    END IF;

    UPDATE controls.roles SET can_make = FALSE WHERE tenant = 't' AND actor = 'm';
    IF controls.consume('t', 'm', 'roles', 'src', 'dest', 1, 100, 'USD') IS DISTINCT FROM FALSE THEN
        RAISE EXCEPTION 'Consumption must be denied after the maker role is revoked';
    END IF;
    UPDATE controls.roles SET can_make = TRUE WHERE tenant = 't' AND actor = 'm';
    UPDATE controls.roles SET can_check = FALSE WHERE tenant = 't' AND actor = 'c';
    IF controls.consume('t', 'm', 'roles', 'src', 'dest', 1, 100, 'USD') IS DISTINCT FROM FALSE THEN
        RAISE EXCEPTION 'Consumption must be denied after the approving checker role is revoked';
    END IF;
    UPDATE controls.roles SET can_check = TRUE WHERE tenant = 't' AND actor = 'c';
    IF controls.consume('t', 'm', 'roles', 'src', 'dest', 1, 100, 'USD') IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Consumption must succeed once both roles are restored';
    END IF;
END;
$$;
