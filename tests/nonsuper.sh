#!/bin/bash
# Supabase의 postgres 계정처럼 최고 권한이 없는 역할로 setup.sql이 설치되는지 확인
set -e; U=${TEST_PG:-postgres://postgres:postgres@127.0.0.1:5432/postgres}; B=${U%/*}; H=${B#*@}
psql -q $U -c 'drop database if exists sm_ns with (force)' -c 'drop role if exists sm_owner' -c "create role sm_owner login password 'x' createrole" -c 'create database sm_ns'
psql -q -v ON_ERROR_STOP=1 $B/sm_ns -f tests/stub.sql -c 'create schema extensions' -c 'create extension pgcrypto with schema extensions' -c 'grant create, usage on schema public to sm_owner' -c 'grant create on database sm_ns to sm_owner' -c 'grant usage on schema auth, extensions to sm_owner' -c 'grant all on all tables in schema auth to sm_owner' -c 'alter publication supabase_realtime owner to sm_owner' >/dev/null
psql -q -v ON_ERROR_STOP=1 postgres://sm_owner:x@$H/sm_ns -f supabase/setup.sql -c "select app.setup_owner('a@gmail.com','시완')"
psql -qAt $B/sm_ns -c "insert into auth.users(id,email,raw_app_meta_data) values ('00000000-0000-0000-0000-000000000001','a@gmail.com','{\"provider\":\"google\"}')" -c "set role authenticated" -c "select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false)" -c "select session_start()->'me'->>'role'" -c "select length(backup_export(backup_create(),'1234567890'))>100"
