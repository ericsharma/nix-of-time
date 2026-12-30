# Amazon Bedrock for Pi

[Pi](https://github.com/ericsharma/etd/blob/main/docs/PI.md) on trigkey can use open-weight models from Amazon Bedrock. There is no service and no Nix module: Pi signs its requests with an AWS profile that reads the key from sops.

**Status 2026-12-30: connected, but no answer yet.** AWS gives this account a limit of 0 tokens per minute for these models, so each request fails with `Too many tokens, please wait before trying again`. These limits are not adjustable in Service Quotas: AWS Support has to raise them (Board #463).

| Item | Value |
|------|-------|
| AWS account | 297681904755, admin profile `personal` ([sign in](backup.md#off-site-copy-s3)) |
| Region | us-east-1 |
| Models | `zai.glm-5`, `moonshotai.kimi-k2.5`, `deepseek.v3.2` |
| IAM user | `pi-bedrock`, inline policy `pi-bedrock-models`: only these models, nothing else in AWS, and **only until 2027-03-30** |
| Key | `bedrock/credentials` in `secrets/secrets.yaml`, in the JSON format of `credential_process` |
| AWS profile | `pi-bedrock` in `~/.aws/config` |
| Pi | `amazon-bedrock` in `~/.pi/agent/auth.json`, with only `AWS_PROFILE` and `AWS_REGION`. `settings.json` keeps Codex as the default model. |
| Budget | `pi-bedrock-20-USD`: all costs of the account, before credits. At $20 in a month it attaches the deny policy `pi-bedrock-budget-spent` to `pi-bedrock`, through the role `budgets-block-pi-bedrock`. |

```sh
pi --model amazon-bedrock/zai.glm-5
```

## Files outside this repository

`~/.aws/config`:

```ini
[profile pi-bedrock]
region = us-east-1
credential_process = /run/current-system/sw/bin/sops -d --extract '["bedrock"]["credentials"]' /home/eric/nixos-config/secrets/secrets.yaml
```

`~/.pi/agent/auth.json`, next to the other logins:

```json
"amazon-bedrock": { "type": "api_key", "env": { "AWS_PROFILE": "pi-bedrock", "AWS_REGION": "us-east-1" } }
```

## Renew it

1. Make a second key and store it:

```sh
aws iam create-access-key --profile personal --user-name pi-bedrock --output json \
  | jq -c '.AccessKey | {Version: 1, AccessKeyId, SecretAccessKey}' | jq -Rs 'rtrimstr("\n")' \
  | sops set --value-stdin secrets/secrets.yaml '["bedrock"]["credentials"]'
```

2. Set a new date in `aws:CurrentTime` of the policy `pi-bedrock-models`.
3. Commit and push `secrets.yaml`, and start Pi again.
4. Delete the old key with `aws iam delete-access-key`.

## Check the limit

```sh
aws service-quotas list-service-quotas --profile personal --region us-east-1 --service-code bedrock --output json \
  | jq -r '.Quotas[] | select(.QuotaName | test("tokens per minute.*(GLM 5|Kimi K2.5|DeepSeek V3.2)$")) | [.QuotaName, .Value] | @tsv'
```

In a region that the account has not used yet, this shows the AWS defaults and not the limits of the account.

## Traps

- **A Bedrock API key (bearer token) does not work.** The organization's SCP denies `bedrock:CallWithBearerToken` outside us-east-2. Signed requests are allowed.
- **Without `defaultProvider` in `settings.json`**, Pi takes Claude Opus 5.5 on Bedrock as its default model, and this account cannot use it.
- **The budget is not an exact limit.** AWS updates billing data about once a day, so spend can pass $20 before the block.
- **After a block**, check that the policy is gone before you use Pi again: `aws iam list-attached-user-policies --profile personal --user-name pi-bedrock`. The AWS docs do not say that a new month removes it.
- **"not available for this account"** (Claude Opus 5.5, Sonnet 5.5, Fable 5.2, Kimi K3.1, GLM 5.4): AWS decides this for each account, and only AWS Sales can change it. `get-foundation-model-availability` says `AUTHORIZED` anyway.
- **To add a model**, add its ARN to `pi-bedrock-models`. The user cannot accept a Marketplace agreement, so a Claude model needs one from the `personal` profile first.
