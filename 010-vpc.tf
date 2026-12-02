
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


python3 -c "import socket; s=socket.create_connection(('WRITER_ENDPOINT',5432),10); print('Database port 5432 reachable'); s.close()"


import psycopg2
from getpass import getpass

conn = psycopg2.connect(
    host="AURORA_WRITER_ENDPOINT",
    port=5432,
    dbname="paymentstatuscheck",
    user="pscadmin",
    password=getpass("Master password: "),
    sslmode="require",
    connect_timeout=10
)

print("Database connection successful")