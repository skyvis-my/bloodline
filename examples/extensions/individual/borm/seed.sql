CREATE SCHEMA hp;

CREATE TABLE hp.projects (
    tenant text NOT NULL,
    id text NOT NULL,
    title text NOT NULL,
    PRIMARY KEY (tenant, id)
);

INSERT INTO hp.projects (tenant, id, title) VALUES
    ('example', '7', 'Harbour catalog'),
    ('other', '7', 'Private catalog'),
    ('other', '8', 'Another private catalog');
