-- Apply the generated workspace's sql/*.sql migrations first.
INSERT INTO hp.projects (tenant, id) VALUES ('example', '7'), ('example', '8'), ('other', '7');

INSERT INTO hp.grants (tenant, subject, resource, permission, enabled) VALUES
    ('example', 'i5:local:member', '7', 'project.state.write', true),
    ('example', 'i5:local:member', '7', 'project.state.read', true);
