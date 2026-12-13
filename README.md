# ASOScan ASO score step for Bitrise, Codemagic and Appcircle

This step runs after a release build. It prints your app's ASOScan ASO score and its open ASO recommendations in the build log. It also prints a link to the recommendations screen in ASOScan.

ASOScan is one platform for the whole App Store Optimization (ASO) job on the App Store and Google Play. It gives you keyword intelligence from a six-source opportunity engine and daily rank tracking on iOS and Android in every store market. It also gives you competitor intelligence with metadata-change diffs and a metadata simulator that scores a draft before it ships. AI is built into every surface: native-language metadata generation, review replies in the reviewer's own language, keyword suggestions and recommendations. ASOScan also has review sentiment analysis and custom alerts. Screenshot Studio makes App Store and Google Play screenshot sets, and an AI review checks the screenshots that are live on your listing. You can connect App Store Connect and Play Console accounts for first-party data and in-tool review replies. AI Visibility measures how often AI assistants recommend an app. ASOScan also gives you client-ready reports, ASOScan inside ChatGPT over your own data, and a self-serve public API with signed webhooks on every paid plan. This step uses that public API.

The step is read-only. Both calls cost 0 API credits.

## What the step prints

The ASO score has an overall value out of 100 and three pillars out of 25: metadata, ratings and conversion. The score measures listing coverage. It tells you if each field is present and uses a sensible share of its character limit. It does not judge the quality of the copy or of the screenshots.

The step then lists the open ASO recommendations, sorted by priority (critical, high, medium, low). Each one shows its title and a short reason. Recommendations that you marked done or discarded, and those that ASOScan no longer detects, are not shown.

Example log:

```text
ASOScan ASO score (iOS): 64/100, grade C
  Metadata    20/25
  Ratings     22/25
  Conversion  14/25 (proxy)
The score measures listing coverage (each field present and a sensible length), not copy quality.

Open ASO recommendations: 2
  [critical] Fill the subtitle
      The subtitle is empty. It is an indexed field on the App Store.
  [low] Add a promotional text
      Promotional text can change without a new app version.

See them in ASOScan: https://asoscan.com/apps/11111111-2222-3333-4444-555555555555/metadata/recommendations
Exported ASOSCAN_SCORE, ASOSCAN_OPEN_RECOMMENDATIONS.
```

## Before you start

You need these items:

1. An ASOScan paid plan. Every paid plan includes the public API.
2. An API key with read scope. Create it in ASOScan in Settings, then API access. ASOScan shows the key once, so store it at that time. The key starts with `asosk_live_`.
3. The ASOScan app ID. It is the GUID in the app's ASOScan URL, for example `https://asoscan.com/apps/<app id>/...`.

Store the API key as a secret in your CI service. Do not put the key in a workflow file.

## Inputs

| Input | Required | Description |
| --- | --- | --- |
| `api_key` | Yes | ASOScan API key with read scope. |
| `app_id` | Yes | The app's ID in ASOScan. |
| `country` | No | Two-letter store country code, for example `us`. If it is empty, the API uses the app's default country. |
| `fail_below_score` | No | Whole number from 0 to 100. If it is set, the step fails when the score is lower than this value, or when the API call fails. |

Each CI service names the inputs differently. The step reads all three names:

| Input | Bitrise | Appcircle | Codemagic |
| --- | --- | --- | --- |
| API key | `api_key` | `AC_ASOSCAN_API_KEY` | `ASOSCAN_API_KEY` |
| App ID | `app_id` | `AC_ASOSCAN_APP_ID` | `ASOSCAN_APP_ID` |
| Country | `country` | `AC_ASOSCAN_COUNTRY` | `ASOSCAN_COUNTRY` |
| Fail below score | `fail_below_score` | `AC_ASOSCAN_FAIL_BELOW_SCORE` | `ASOSCAN_FAIL_BELOW_SCORE` |

## Outputs

| Output | Description |
| --- | --- |
| `ASOSCAN_SCORE` | The overall ASO score, 0 to 100. |
| `ASOSCAN_OPEN_RECOMMENDATIONS` | The number of open ASO recommendations. |

On Bitrise, the step exports the outputs with `envman`. On Appcircle, it writes them to `$AC_ENV_FILE_PATH`. On Codemagic, it writes them to `$CM_ENV`. Later steps in the same build can read them.

## Errors

If the API returns an error, the step prints the error title and detail with an `@@[error]` prefix. The build then continues. If `fail_below_score` is set, the step fails instead.

| HTTP status | Meaning |
| --- | --- |
| 401 | The API key is missing, not valid, or revoked. |
| 402 | The monthly credit allowance is used up. |
| 403 | Your plan does not include the API, or the key does not have the read scope. |
| 404 | The app ID is wrong, or the app is not in your account. |
| 429 | Too many requests with this key. Run the build again later. |

The step stops with exit code 1 if `api_key` or `app_id` is missing. The step never prints the API key.

## Setup on Bitrise

1. Open the app on Bitrise and go to Workflow Editor, then Secrets.
2. Add a secret `ASOSCAN_API_KEY` with your key.
3. Add the step after your release build step:

```yaml
- git::https://github.com/ASOScan/asoscan-ci-step.git@1.0.0:
    title: ASOScan ASO score
    inputs:
      - api_key: $ASOSCAN_API_KEY
      - app_id: 11111111-2222-3333-4444-555555555555
      - country: us
```

## Setup on Appcircle

1. Go to Environment Variables and create a group, for example `asoscan`.
2. Add `ASOSCAN_API_KEY` as a secret variable, and add `ASOSCAN_APP_ID`.
3. Attach the group to the build profile configuration.
4. Add the ASOScan ASO Score step after the build step in the workflow.

The step inputs read `$ASOSCAN_API_KEY` and `$ASOSCAN_APP_ID` by default. You can change them in the step settings.

## Setup on Codemagic

1. In the app settings, go to Environment variables.
2. Add `ASOSCAN_API_KEY` to a group named `asoscan` and select Secure.
3. Add the group and a script to `codemagic.yaml`, after the build script:

```yaml
workflows:
  ios-release:
    environment:
      groups:
        - asoscan
      vars:
        ASOSCAN_APP_ID: 11111111-2222-3333-4444-555555555555
        ASOSCAN_COUNTRY: us
    scripts:
      # ... your build scripts ...
      - name: ASOScan ASO score
        script: |
          curl -fsSL https://raw.githubusercontent.com/ASOScan/asoscan-ci-step/1.0.0/main.rb -o /tmp/asoscan.rb
          ruby /tmp/asoscan.rb
```

## Requirements

The step needs Ruby 2.7 or later. It uses only the Ruby standard library.

## Run the tests

```bash
ruby test/test_main.rb
```

The tests start a local HTTP stub, so they do not call the ASOScan API.

## Source code

The source code is at https://github.com/ASOScan/asoscan-ci-step.
