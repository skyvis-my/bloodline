-- Retain identifiers and receipt history across logical deletion.
ALTER TABLE hp.projects ADD COLUMN deleted boolean NOT NULL DEFAULT false;
