# The investigation side: components and the values to fill in

Everything here is built and switched off or in its safe mode by default. Moving to another environment is a change of values in
`dev.tfvars` (or the environment's own tfvars) and in Secrets Manager, not a change of code.

| Component | Files | Default | Switch or values |
|---|---|---|---|
| Runtime | `320`, `agents/investigation/main.py` | on | `agent_model_id`; the runtime gets `GATEWAY_URL`, `BEDROCK_MODEL_ID`, `MEMORY_ENABLED`, `MEMORY_ID` |
| Gateway | `360` | on, five targets | `investigation_gateway_name`, `investigation_gateway_policy_mode` (`LOG_ONLY` or `ENFORCE`) |
| Policy | `340`, `360` | engine attached, mode `LOG_ONLY`, no policies | `investigation_policy_enabled = true` creates a permit rule for each tool; `investigation_policies` adds the client's own Cedar rules |
| Memory | `350`, `320`, `agents/investigation/main.py` | resource created, agent does not use it | `investigation_memory_enabled = true`; retention in `investigation_memory_retention_days` |
| Identity | `330`, `390`, `391` | inbound IAM (SigV4); outbound credentials in the tool Lambdas | the secrets below |
| S/4HANA tool | `390`, `lambda/s4hana-tool` | mock data | `s4hana_integration_mode = "LIVE"`, `s4hana_api_settings`, `s4hana_api_secret_arn` |
| SPVR tool | `391`, `lambda/spvr_tool` | built-in register | `spvr_integration_mode = "LIVE"`, `spvr_api_settings`, `spvr_api_secret_arn` |

## The tool settings (`s4hana_api_settings`, `spvr_api_settings`)

They become the Lambda's environment variables.

| Setting | Meaning |
|---|---|
| `API_BASE_URL` | The API gateway's base address |
| `API1_PATH`, `API2_PATH` (S/4HANA), `API3_PATH` (SPVR) | The path of each call |
| `API1_METHOD`, `API2_METHOD`, `API3_METHOD` | `GET` (the default) or `POST` |
| `API_PARAM_MAP` | JSON that renames the tool's argument names to the API's, for example `{"po_id":"poId","supplier_invoice_id":"supplierInvoiceId"}` |
| `API_RESPONSE_KEY` | The key the API wraps its answer in, if it does |
| `API_DATE_FORMAT` | The date format the API returns, `%m/%d/%Y` by default |
| `API_AUTH` | `NONE`, `API_KEY`, `HEADERS` or `OAUTH` |

## The credentials (Secrets Manager, JSON, named by `*_api_secret_arn`)

| `API_AUTH` | The secret holds |
|---|---|
| `API_KEY` | `{"api_key": "...", "header": "x-api-key"}` |
| `HEADERS` | `{"<header name>": "<value>", ...}`; every pair is sent as a header |
| `OAUTH` | `{"token_url": "...", "client_id": "...", "client_secret": "...", "scope": "..."}` (scope is optional) |

The tool role is allowed to read only the secret named, and the key it is encrypted with.

## Policy rules

The default policies permit exactly the six tools of the five targets. Once `investigation_gateway_policy_mode` is `ENFORCE`,
a call to anything else is refused. Start in `LOG_ONLY`, read what the engine records, then enforce. The client's own rules are
Cedar statements in `investigation_policies`.

## What is not verified

- The Terraform was written without running `terraform plan`. The resource arguments for the policy and the memory depend on
  the AWS provider version in use, so the plan is the first check.
- The Cedar action and resource names, and the memory permissions, follow AgentCore's documentation as understood here and
  may need adjusting against the service.
- The network path from the tool Lambdas to the API gateway (VPC placement, routes and security groups) is not part of this code.
