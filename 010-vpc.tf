
# =========================================================
# 010 - VPC
# Project: Boeing Helpdesk Payment Status Check
# =========================================================

resource "aws_vpc" "psc" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${var.project_name}-vpc-${var.environment}"
  }
}


PSC database deployment
Boeing GovCloud dev | EC2 SSM command runbook | 03 December 2026 IST
Status: 13 of 28 steps completed. Resume at Step 14. Commands in Steps 1–13 are historical reference, not instructions to rerun. Execute each remaining command separately; stop on unexpected results. Never copy passwords or IAM tokens into this document. Transfer only through client-approved channels.
Steps 1–4 | Completed preparation
Uploaded setup_integ_app_role.sql and 001_init.sql to the attachments bucket under db-migration/. Connected via SSM to boeing-isc-postgres-client-dev (i-0a3c65c6f84fb537a). Linux shell: sh-5.1$.
psql --version
sudo dnf install -y postgresql
sudo dnf repolist
sudo dnf makecache --refresh --setopt=timeout=15 --setopt=retries=1
psql unavailable; RHUI timed out. Do not retry these failed installation commands.
python3 --version
python3 -m ensurepip --version
python3 -m ensurepip --user
python3 -m pip install --user --timeout 15 --retries 1 psycopg2-binary
python3 -m pip show psycopg2-binary
python3 -m pip install --user --timeout 15 --retries 1 boto3
mkdir -p -m 700 /tmp/psc-sql
Python 3.9.25, psycopg2-binary 2.9.12 and boto3 installed. Aurora writer and proxy TCP 5432 were reachable.
 
Completed | S3 access and database login
Step 5 | Download SQL files
Initial HeadObject 403 resolved after adding temporary S3 GetObject and KMS Decrypt inline policy to aws_iam_role.ec2_ssm in 550-ec2-ssm-postgresql-client.tf and deploying through GitLab. Both downloads succeeded.
python3 -c "import boto3; print(boto3.client('sts', region_name='us-gov-west-1').get_caller_identity()['Arn'])"
python3 - <<'PY'
import boto3
s3 = boto3.client("s3", region_name="us-gov-west-1")
bucket = "boeing-isc-psc-secret-002512087831-attachments"
for filename in ["setup_integ_app_role.sql", "001_init.sql"]:
    s3.download_file(bucket, "db-migration/" + filename,
                     "/tmp/psc-sql/" + filename)
    print("Downloaded:", filename)
PY
Step 6 | Verify files
ls -lh /tmp/psc-sql/
Both files present: approximately 40 KB and 1.1 KB.
Step 7 | Connect and verify version
If Python session is still open, skip reconnection. If closed, run python3 in Linux shell, then paste the following Python commands. This is also the recovery procedure for remaining steps.
python3
import psycopg2
from getpass import getpass
conn = psycopg2.connect(
    host="boeing-isc-dev-aurora.cluster-c9lxjplqewvz.us-gov-west-1.rds.amazonaws.com",
    port=5432, dbname="paymentstatuscheck", user="pscadmin",
    password=getpass("Master password: "),
    sslmode="require", connect_timeout=10)
cur = conn.cursor()
conn.autocommit = True
Use Aurora master secret password. sslmode=require encrypts but does not verify server identity; use approved CA and verify-full when available.
 
Completed | Role and schema deployment
cur.execute("SELECT current_database(), current_user;"); print(cur.fetchall())
cur.execute("SHOW server_version;"); print(cur.fetchone())
Confirmed paymentstatuscheck / pscadmin and PostgreSQL 16.13. Earlier SHOE typo caused aborted transaction; conn.rollback() resolved it.
Step 8 | Check role
cur.execute("SELECT rolname FROM pg_roles WHERE rolname = 'integ_app';"); print(cur.fetchall())
Observed [] (role absent before creation).
Step 9 | Create role
conn.commit(); conn.autocommit = True; cur.execute(open("/tmp/psc-sql/setup_integ_app_role.sql", encoding="utf-8").read())
Executed without error. Script has its own BEGIN/COMMIT.
Step 10 | Verify role
cur.execute("SELECT rolname, rolcanlogin FROM pg_roles WHERE rolname = 'integ_app';"); print(cur.fetchall())
Observed [('integ_app', True)].
Step 11 | Verify CONNECT
cur.execute("SELECT has_database_privilege('integ_app', 'paymentstatuscheck', 'CONNECT');"); print(cur.fetchone())
Observed (True,).
Step 12 | Set application password
cur.execute("ALTER ROLE integ_app WITH PASSWORD %s;", (getpass("Application DB password: "),))
Executed without error using password already populated in application secret.
Step 13 | Deploy schema
cur.execute(open("/tmp/psc-sql/001_init.sql", encoding="utf-8").read())
Executed without error with autocommit enabled. Do not rerun. Verify actual objects next. A committed script cannot be undone by rollback.
 
Resume here | Schema verification
Use the existing Python >>> prompt and cur/conn. If session closed, reconnect using Step 7 only. The expected counts below are based on the previously reviewed schema; compare with the actual approved SQL if different.
Step 14 | Verify schema
cur.execute("SELECT schema_name FROM information_schema.schemata WHERE schema_name = 'ps';"); print(cur.fetchall())
Expected [('ps',)].
Step 15 | Count tables
cur.execute("SELECT count(*) FROM information_schema.tables WHERE table_schema = 'ps' AND table_type = 'BASE TABLE';"); print(cur.fetchone())
Expected 15 based on reviewed schema.
Step 16 | List tables
cur.execute("SELECT table_name FROM information_schema.tables WHERE table_schema = 'ps' AND table_type = 'BASE TABLE' ORDER BY table_name;"); print(*cur.fetchall(), sep="\n")
Compare table names against approved 001_init.sql.
Step 17 | Verify indexes
cur.execute("SELECT tablename, indexname FROM pg_indexes WHERE schemaname = 'ps' ORDER BY tablename, indexname;"); print(*cur.fetchall(), sep="\n")
Compare with 29 explicit indexes in reviewed SQL; total may be higher because primary/unique constraints create indexes.
Step 18 | Verify constraints
cur.execute("SELECT table_name, constraint_name, constraint_type FROM information_schema.table_constraints WHERE table_schema = 'ps' ORDER BY table_name, constraint_name;"); print(*cur.fetchall(), sep="\n")
Compare primary, foreign, unique and check constraints with approved SQL.
 
Schema verification | Continued
Step 19 | Verify functions and triggers
cur.execute("SELECT proname FROM pg_proc JOIN pg_namespace n ON n.oid = pronamespace WHERE n.nspname = 'ps' ORDER BY proname;"); print(cur.fetchall())
cur.execute("SELECT event_object_table, trigger_name FROM information_schema.triggers WHERE trigger_schema = 'ps' ORDER BY 1,2;"); print(*cur.fetchall(), sep="\n")
Compare functions and triggers with SQL; reviewed schema contains two trigger functions.
Step 20 | Verify seed data
cur.execute("SELECT count(*) FROM ps.status_ref;"); print(cur.fetchone())
cur.execute("SELECT count(*) FROM ps.source_status_map;"); print(cur.fetchone())
Previously reviewed expected counts: 29 and 28 respectively; verify against actual SQL.
Step 21 | Verify application permissions
cur.execute("SELECT has_schema_privilege('integ_app', 'ps', 'USAGE');"); print(cur.fetchone())
cur.execute("SELECT table_name, privilege_type FROM information_schema.role_table_grants WHERE table_schema = 'ps' AND grantee = 'integ_app' ORDER BY 1,2;"); print(*cur.fetchall(), sep="\n")
USAGE should be True. Compare table grants with approved SQL, not blanket grants.
Step 22 | Check ingestion compatibility
cur.execute("SELECT name, to_regclass('ps.' || name) FROM unnest(ARRAY['ingestion_run','ingestion_checkpoint','ingestion_message','workflow_outbox','ingestion_attachment']) AS t(name);"); print(*cur.fetchall(), sep="\n")
Known gap: these five legacy tables are absent from reviewed schema. None is expected unless schema changed. Hold setup_psc_ingestion_role.sql and DB-enabled Lambdas until developer confirms compatibility.
 
Application connectivity | Direct Aurora
Step 23 | Connect as integ_app
app_conn = psycopg2.connect(host=conn.info.host, port=5432, dbname="paymentstatuscheck", user="integ_app", password=getpass("Application DB password: "), sslmode="require", connect_timeout=10)
Use same application secret password. No error expected. Stop if authentication fails.
Step 24 | Verify identity
app_cur = app_conn.cursor(); app_cur.execute("SELECT current_database(), current_user;"); print(app_cur.fetchone())
Expected ('paymentstatuscheck', 'integ_app').
Step 25 | Verify actual table read
app_cur.execute("SELECT count(*) FROM ps.status_ref;"); print(app_cur.fetchone())
Expected same count as Step 20.
Step 26 | Verify effective permissions
app_cur.execute("SELECT tablename, has_table_privilege(current_user, format('%I.%I', schemaname, tablename), 'SELECT'), has_table_privilege(current_user, format('%I.%I', schemaname, tablename), 'INSERT'), has_table_privilege(current_user, format('%I.%I', schemaname, tablename), 'UPDATE') FROM pg_tables WHERE schemaname = 'ps' ORDER BY tablename;"); print(*app_cur.fetchall(), sep="\n")
Columns: table, SELECT, INSERT, UPDATE. Compare with intended grants. No test data is written.
Step 27 | Close direct application session
app_cur.close(); app_conn.close()
Direct application connectivity verified if Steps 23–26 passed. Keep master session until proxy testing ends.
 
Step 28 | RDS Proxy IAM authentication
28a. In approved AWS console, verify proxy endpoint, target health AVAILABLE, TLS requirement, standard IAM client authentication, and application secret association for integ_app. Verify EC2 role rds-db:connect permits the proxy resource ID and integ_app. Do not grant rds_iam blindly: standard IAM client-to-proxy uses password authentication from proxy to DB.
28b. Python >>> prompt. Enter exact proxy endpoint hostname from console (not writer endpoint, no https://). The endpoint was not available verbatim in the current record.
import boto3
proxy_host = input("RDS Proxy endpoint hostname: ").strip()
rds = boto3.client("rds", region_name="us-gov-west-1")
token = rds.generate_db_auth_token(DBHostname=proxy_host, Port=5432, DBUsername="integ_app", Region="us-gov-west-1")
28c. Connect immediately; IAM token is short-lived. Do not print token.
proxy_conn = psycopg2.connect(host=proxy_host, port=5432, dbname="paymentstatuscheck", user="integ_app", password=token, sslmode="require", connect_timeout=10)
28d. Verify identity and read.
proxy_cur = proxy_conn.cursor(); proxy_cur.execute("SELECT current_database(), current_user;"); print(proxy_cur.fetchone())
proxy_cur.execute("SELECT count(*) FROM ps.status_ref;"); print(proxy_cur.fetchone())
Expected paymentstatuscheck / integ_app and same seed count. If error, stop; check target health, secret, IAM and network. Do not change authentication mode without approval.
proxy_cur.close(); proxy_conn.close(); del token
cur.close(); conn.close()
exit()
After Step 28
Report results before enabling DB operations. Resolve missing ingestion tables and developer code compatibility first. Restore Lambda DB operations only via approved GitLab deployment, then run end-to-end tests. Remove temporary migration S3 access and temporary master/direct Aurora access after approval. No schema drop or automatic migration is authorized by this runbook.


