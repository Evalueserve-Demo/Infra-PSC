
# =========================================================
# 330 - AGENTCORE IDENTITY
# =========================================================
#
# Authentication strategy:
#
# 1. AgentCore Runtime workload identity is managed
#    automatically by AWS.
#
# 2. Investigation Invocation Lambda uses IAM
#    authentication to invoke the AgentCore Runtime.
#
# 3. AgentCore Gateway will use IAM (SigV4)
#    inbound authorization in stage #360.
#
# 4. Enterprise tool authentication happens in the tool Lambdas
#    (390, 391): they read their credentials from Secrets Manager and
#    send them as the API requires (API key, headers or OAuth; see
#    API_AUTH in those Lambdas). The S/4HANA API takes two headers
#    (X-IBM-Client-Id and X-IBM-Client-Secret), which an AgentCore
#    credential provider holding one key cannot send.
#
# 5. No OAuth credential provider is created here. If an API is moved
#    to a gateway API target, its credential provider belongs here.
#
# 6. No placeholder credentials, ARNs or secrets.
#
# =========================================================

