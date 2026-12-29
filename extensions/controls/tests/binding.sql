DO $$
BEGIN
    IF controls.propose('t', 'm', 'bind', 'src', 'dest', 1, 100, 'USD') IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Binding proposal must succeed';
    END IF;
    IF controls.approve('t', 'c', 'bind') IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Binding approval must succeed';
    END IF;

    IF controls.consume('t2', 'm', 'bind', 'src', 'dest', 1, 100, 'USD') IS DISTINCT FROM FALSE THEN
        RAISE EXCEPTION 'Changed tenant must be denied';
    END IF;
    IF controls.consume('t', 'm2', 'bind', 'src', 'dest', 1, 100, 'USD') IS DISTINCT FROM FALSE THEN
        RAISE EXCEPTION 'Changed maker must be denied';
    END IF;
    IF controls.consume('t', 'm', 'bind2', 'src', 'dest', 1, 100, 'USD') IS DISTINCT FROM FALSE THEN
        RAISE EXCEPTION 'Changed request ID must be denied';
    END IF;
    IF controls.consume('t', 'm', 'bind', 'src2', 'dest', 1, 100, 'USD') IS DISTINCT FROM FALSE THEN
        RAISE EXCEPTION 'Changed source must be denied';
    END IF;
    IF controls.consume('t', 'm', 'bind', 'src', 'dest2', 1, 100, 'USD') IS DISTINCT FROM FALSE THEN
        RAISE EXCEPTION 'Changed destination must be denied';
    END IF;
    IF controls.consume('t', 'm', 'bind', 'src', 'dest', 2, 100, 'USD') IS DISTINCT FROM FALSE THEN
        RAISE EXCEPTION 'Changed beneficiary version must be denied';
    END IF;
    IF controls.consume('t', 'm', 'bind', 'src', 'dest', 1, 101, 'USD') IS DISTINCT FROM FALSE THEN
        RAISE EXCEPTION 'Changed amount must be denied';
    END IF;
    IF controls.consume('t', 'm', 'bind', 'src', 'dest', 1, 100, 'EUR') IS DISTINCT FROM FALSE THEN
        RAISE EXCEPTION 'Changed currency must be denied';
    END IF;

    IF controls.consume('t', 'm', 'bind', 'src', 'dest', 1, 100, 'USD') IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Original request must still succeed';
    END IF;
END;
$$;
