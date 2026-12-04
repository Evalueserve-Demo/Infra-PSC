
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


curl -fsS --max-time 30 "http://10.155.30.148:3000/api/dashboard/summary?range=all" | python3 -c '
import json, sys

def display(data, title="SUMMARY"):
    if isinstance(data, dict):
        rows = [(k,v) for k,v in data.items() if not isinstance(v,(dict,list))]
        if rows:
            print("\n" + title.upper())
            print("-" * 65)
            for k,v in rows:
                print(f"{k:<30} | {v}")
        for k,v in data.items():
            if isinstance(v,(dict,list)):
                display(v,k)
    elif isinstance(data,list):
        if data and all(isinstance(x,dict) for x in data):
            keys = list(dict.fromkeys(k for x in data for k in x))
            if all(not isinstance(v,(dict,list)) for x in data for v in x.values()):
                print("\n" + title.upper())
                print(" | ".join(f"{k:<20}" for k in keys))
                print("-" * (23 * len(keys)))
                for x in data:
                    print(" | ".join(f"{str(x.get(k, chr(45))):<20}" for k in keys))
            else:
                for i,x in enumerate(data):
                    display(x,str(x.get("date",i+1)))
        else:
            print(title, data)

display(json.load(sys.stdin))
'

