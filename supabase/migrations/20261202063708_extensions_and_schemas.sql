-- Nigeria Wants to Know: schemas and extensions.
--
-- public  : tables and the database functions the app calls through the Data API.
-- private : internal helpers, salts, job state and settings. Not exposed through the API.

create schema if not exists private;
revoke all on schema private from public;

-- Fuzzy text matching for "similar questions" and duplicate hints.
create extension if not exists pg_trgm with schema extensions;
-- HMAC hashing for network prefixes, random salts.
create extension if not exists pgcrypto with schema extensions;
