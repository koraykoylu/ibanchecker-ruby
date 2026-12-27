# ibanchecker

Official Ruby client for the [ibanchecker.cash](https://ibanchecker.cash) IBAN validation API.

Validate IBANs across 92 countries, one at a time or up to 10,000 in one request, see what to read before you pay an account, extract IBANs from free text, look up country format specifications, resolve SWIFT/BIC codes, and draw payment QR codes. No IBAN data is stored or logged; all validation runs in memory at the edge.

## Install

```bash
gem install ibanchecker
```

Or in a Gemfile:

```ruby
gem "ibanchecker"
```

Requires Ruby 2.7 or newer. There are no runtime dependencies: the client is built on `net/http` and `json` from the standard library.

## Quick start

Every call except `country_format` needs an API key. A free key covers single IBAN validation, 100 requests a month, and arrives by email in seconds from [ibanchecker.cash/api-docs](https://ibanchecker.cash/api-docs).

```ruby
require "ibanchecker"

client = IbanChecker::Client.new(ENV["IBANCHECKER_API_KEY"])   # or .new("iban_your_api_key")

result = client.validate("DE89 3704 0044 0532 0130 00")

if result.valid?
  result.country_name   # => "Germany"
  result.bank_name      # => "Commerzbank AG Cologne"
  result.bic            # => "COBADEFFXXX"
else
  result.error          # human-readable reason
  result.error_code     # e.g. "INVALID_COUNTRY"
end
```

## Authentication

`validate`, `validate_bulk`, `extract`, `lookup_bic` and `payment_qr` need an API key. Without one the API answers HTTP 401 and the client raises `IbanChecker::AuthenticationError`. `lookup_bic` used to work without a key; it no longer does. The free key from [ibanchecker.cash/api-docs](https://ibanchecker.cash/api-docs) covers `validate` only, 100 requests a month; paid plans are at [ibanchecker.cash/pricing](https://ibanchecker.cash/pricing).

`country_format` is the only call that works without a key. It is limited to 100 requests an hour per IP, with or without one. Beyond that the API answers HTTP 429 with `error_code` `"RATE_LIMIT_EXCEEDED"`. This hourly limit applies to `country_format` only.

```ruby
client = IbanChecker::Client.new("iban_your_api_key")
client = IbanChecker::Client.new(ENV["IBANCHECKER_API_KEY"])

formats = IbanChecker::Client.new   # country_format only
```

### What each plan can call

| Method | Plan | Largest call |
| --- | --- | --- |
| `validate` | any key, including the free key | one IBAN |
| `validate_bulk` | Basic or above (Basic, Starter, Growth, Enterprise) | 500 IBANs on Basic, 2,500 on Starter, 10,000 on Growth and Enterprise |
| `lookup_bic` | Basic or above (Basic, Starter, Growth, Enterprise) | one BIC |
| `payment_qr` | Basic or above (Basic, Starter, Growth, Enterprise) | one code |
| `extract` | Growth or above (Growth, Enterprise) | 50,000 characters |
| `country_format` | no key needed | one country |

`payment_check` on a result is filled from the Basic plan, `schemes` from the Starter plan.

A key whose email address has a verified account at [ibanchecker.cash/dashboard](https://ibanchecker.cash/dashboard) can try the calls its plan lacks: `validate_bulk` with up to 10 IBANs per call, `lookup_bic`, `payment_qr`, and `extract` with up to 5,000 characters per call. This applies to any plan that lacks the call, so a Basic key with a verified account can try `extract` as well. A call over the size the plan or the trial takes gets HTTP 400 with `error_code` `"TOO_MANY_IBANS"` (bulk) or `"TEXT_TOO_LONG"` (extraction), which the client raises as `IbanChecker::BadRequestError`.

A call outside the key's plan gets HTTP 403 with `error_code` `"PLAN_REQUIRED"`. The client has no class of its own for 403, so it raises `IbanChecker::APIError`; the decoded body on `#response` also carries `required_plan` (`"basic"` or `"growth"`) and `upgrade_url`. See [Error handling](#error-handling).

### How requests are counted

`validate`, `lookup_bic` and `payment_qr` count one request each. `validate_bulk` counts one request per IBAN in the call, and `extract` counts one per IBAN found, with at least one per call. A call that costs more than the requests left this month gets HTTP 429 with `error_code` `"QUOTA_EXCEEDED"`, raised as `IbanChecker::RateLimitError`. The monthly quota is shared by all keys of the same email address.

## Methods

| Method | API key | Description |
| --- | --- | --- |
| `validate(iban)` | required, any plan | Validate a single IBAN. Returns a `ValidationResult`. |
| `validate_bulk(ibans, idempotency_key: nil)` | required, Basic or above | Validate a list, up to the size the plan takes (10 on a trial). Returns a `BatchResult`. |
| `extract(text)` | required, Growth or above | Find and validate IBANs in free text (up to 50,000 chars, 5,000 on a trial). Returns a `BatchResult`. |
| `country_format(country)` | optional | IBAN format spec for an ISO country code. Returns a `FormatSpec`. |
| `lookup_bic(bic)` | required, Basic or above | Resolve an 8 or 11 character BIC. Returns a `BankRecord`. |
| `payment_qr(iban, name, ...)` | required, Basic or above | Draw the EPC payment QR code for a SEPA account. Returns the image as a binary string. |

`country_format` is the one name that differs from the other ibanchecker clients, where it is `getFormat`. `format` is `Kernel#format`, Ruby's `sprintf`, so a method by that name on this class would shadow it for every line inside the class.

### Bulk validation

Needs a key on the Basic plan or above, or a trial (see [What each plan can call](#what-each-plan-can-call)). Each IBAN in the call counts as one request.

```ruby
batch = client.validate_bulk([
  "DE89370400440532013000",
  "GB29NWBK60161331926819",
  "XX00"
])

batch.count         # => 3
batch.valid_count   # => 2
batch.invalid_count # => 1

batch.each do |result|             # results come back in input order
  puts "#{result.iban} #{result.valid? ? 'ok' : result.error_code}"
end
```

`BatchResult` is `Enumerable`, so `map`, `select` and `find` work on it directly. `count` is the API's own count rather than `Enumerable#count`, so reach for `batch.results.count { |r| ... }` when you want the block form.

A call that timed out may still have been charged. Send an idempotency key with it, and the same key with the same list is answered again within 24 hours without using more requests. The key is 16 to 128 visible ASCII characters, a UUID for example. The default timeout is 10 seconds; give the client a longer one for a list of thousands.

```ruby
require "securerandom"

client = IbanChecker::Client.new(ENV["IBANCHECKER_API_KEY"], timeout: 60.0)
key = SecureRandom.uuid   # keep it with the list until you have the answer
batch = client.validate_bulk(ibans, idempotency_key: key)
```

### Payment check

`result.payment_check` holds what to read before you pay a valid IBAN: `bank_status` (`"active"`, `"merged"`, `"closed"`, or `nil` when no bank is held for the code), `bank_code_withdrawn`, and `warnings`. A warning has a `code` (`BANK_MERGED`, `BANK_CLOSED`, `BANK_CODE_WITHDRAWN`, `BANK_NOTICE`, `SORT_CODE_MISMATCH`, `NATIONAL_CHECK_FAILED`), a `message`, and, where one is held, the bank's `successor` and the `source` of the notice.

None of it changes `valid?`, and it does not say whether the account exists or whose it is. It comes with the Basic plan and above; below it, on trial calls and on an invalid IBAN it is `nil`.

```ruby
result = client.validate("ES0200750418150200051332")

result.payment_check&.warnings&.each do |warning|
  puts "#{warning.code} #{warning.message}"      # BANK_MERGED Banco Popular was absorbed by ...
  puts "#{warning.successor} #{warning.source}"  # Banco Santander https://www.santander.com/...
end
```

### Payment schemes

`result.schemes` tells whether the bank takes part in SEPA Credit Transfer (`sct`), SEPA Instant (`sct_inst`), the two direct debit schemes (`sdd_core`, `sdd_b2b`) and Verification of Payee (`vop`), as the EPC registers stand on the day of the call. Each is `true`, `false` or `nil` when it is not known; all five are `nil` for a bank that has closed or merged.

It comes with the Starter plan and above; below it, on trial calls and when the bank is not in the directory it is `nil`. `lookup_bic` returns the same `schemes` from the Basic plan.

```ruby
puts "The bank takes instant payments" if result.schemes&.sct_inst
```

### Payment QR code

`payment_qr` draws the EPC payment QR code, also called GiroCode, that banking apps read to fill in a SEPA transfer. It returns the image itself, an SVG or a PNG.

```ruby
png = client.payment_qr(
  "DE89370400440532013000",
  "Example GmbH",                  # the beneficiary
  amount: "49.90",                 # euros
  reference: "Invoice 2026-118",
  format: "png",                   # "svg" by default
  size: 512                        # pixels, 128 to 2048
)
File.binwrite("invoice.png", png)
```

A code carries `reference` (free text) or `structured_reference` (ISO 11649, `RF...`), not both. `bic`, `purpose` and `info` are optional. A field that cannot go into the code raises `BadRequestError` with `error_code` `"INVALID_QR_FIELD"` and its name in `e.response["field"]`, and uses no request. Nothing is stored.

### Extract from text

Needs a key on the Growth plan or above, or a trial. Each IBAN found counts as one request, with at least one per call.

```ruby
batch = client.extract("Please wire to DE89 3704 0044 0532 0130 00 by Friday.")

batch.map { |r| [r.iban, r.bank_name] }
# => [["DE89370400440532013000", "Commerzbank AG Cologne"]]
```

### Country format and BIC lookup

`country_format` works without a key. `lookup_bic` needs a key on the Basic plan or above, or a trial.

```ruby
format = client.country_format("DE")
format.length    # => 22
format.example   # => "DE89370400440532013000"

format.bban_fields.map { |f| "#{f.label} (#{f.length})" }
# => ["BLZ (8)", "Account No. (10)"]

bank = client.lookup_bic("DEUTDEFF")
bank.bank_name   # => "Deutsche Bank AG Frankfurt"
bank.city        # => "FRANKFURT AM MAIN"
bank.sepa        # => true
```

### The national check digit

For a number of countries the API also runs the national account check digit on top of the ISO 13616 check, and reports it on `national_check_valid`. It is advisory: an IBAN with `valid?` true is a valid IBAN whatever this says. A `false` usually means a transcription error in the account number. It is `nil` where the country has no such scheme.

```ruby
result = client.validate("DE84100100100532013000")

if result.valid? && result.national_check_valid == false
  puts "Valid IBAN, but the account number looks mistyped."
end
```

`valid?` is the only predicate method on the models, because it is the only field that is always a boolean. `national_check_valid` and `sepa` can each be `nil`, and `nil` there means "not known for this IBAN" rather than "no", so they are plain readers and you compare them explicitly.

### Bank logo

`result.bank_logo` and `bank.bank_logo` are an `IbanChecker::BankLogo` or `nil`. It carries the mark the ibanchecker.cash result card shows: a file for light backgrounds, a file for dark backgrounds (the same URL when one file reads on both), whether the dark file needs a light chip behind it, and the format (`svg`, `png` or `webp`). Logos come with the Basic plan and above: on the Free plan, trial calls included, the field is always `nil`. On a paid plan it is `nil` when no verified logo is held for the bank (every logo is checked by hand against the bank's current mark, so not every bank has one yet) or when the bank code belongs to an institution other than the BIC's holder. The logos are the banks' trademarks, provided to identify the bank.

```ruby
if (logo = result.bank_logo)
  [logo.on_light, logo.on_dark, logo.dark_needs_light_backing, logo.format]
end
```

## Error handling

A malformed IBAN is **not** an error: `validate` returns a `ValidationResult` with `valid?` false. Errors are raised when the API refuses the request (400, an empty IBAN included), the key (401) or the plan (403), when a country code or BIC is not found (404), when a limit is reached (429), and on server-side or transport problems.

```ruby
begin
  bank = client.lookup_bic("ZZZZZZZZ")
rescue IbanChecker::NotFoundError
  puts "No bank for that BIC"
rescue IbanChecker::RateLimitError => e
  puts "Slow down: #{e.message}"
rescue IbanChecker::AuthenticationError
  puts "Check your API key"
rescue IbanChecker::APIError => e
  raise unless e.error_code == "PLAN_REQUIRED"

  puts "Needs the #{e.response["required_plan"]} plan: #{e.response["upgrade_url"]}"
end
```

| Class | Raised when |
| --- | --- |
| `IbanChecker::BadRequestError` | HTTP 400, the request was malformed (`error_code` `"INVALID_QR_FIELD"` or `"INVALID_IDEMPOTENCY_KEY"` among others), or over the size the plan or the trial takes (`"TOO_MANY_IBANS"` or `"TEXT_TOO_LONG"`) |
| `IbanChecker::AuthenticationError` | HTTP 401, the API key is missing, invalid or inactive; every call except `country_format` gets this without a key |
| `IbanChecker::NotFoundError` | HTTP 404, no such country code or BIC |
| `IbanChecker::RateLimitError` | HTTP 429, the monthly quota, shared by all keys of the same email address, was exceeded or the call costs more than the requests left (`error_code` `"QUOTA_EXCEEDED"`), or `country_format`, with or without a key, went over 100 requests an hour per IP (`"RATE_LIMIT_EXCEEDED"`) |
| `IbanChecker::APIError` | any other error status, including HTTP 403 for a call outside the key's plan (`error_code` `"PLAN_REQUIRED"`), or a body that could not be read |
| `IbanChecker::TransportError` | the request never reached the API: DNS, TLS, connection, timeout |

All of them inherit from `IbanChecker::Error`, so one `rescue IbanChecker::Error` catches everything this gem raises. Each carries `#status`, `#error_code` and `#response`.

## Timeouts

```ruby
client = IbanChecker::Client.new(ENV["IBANCHECKER_API_KEY"], timeout: 3.0)   # seconds, applied to connect and read
```

## Using your own HTTP stack

The client ships a `net/http` transport and needs nothing installed. If your application already has an HTTP layer, pass anything that responds to `call(method, url, headers, body)` and returns an object with `#status` and `#body`. This is also how the test suite runs without a network.

```ruby
class MyTransport
  def call(method, url, headers, body)
    # ... your HTTP stack here
    IbanChecker::Transport::Response.new(status, response_body)
  end
end

client = IbanChecker::Client.new("iban_your_api_key", transport: MyTransport.new)
```

The bundled transport follows a redirect only when it stays on the same host, so an `http` base URL upgrading to `https` works, and a redirect elsewhere raises `TransportError` instead of forwarding your API key to another host.

## Raw responses

Every model keeps the untouched response body on `#raw`, so a field added to the API later is reachable without waiting for a client release.

```ruby
result = client.validate("DE89370400440532013000")
result.raw["transfer_type"]   # => "SEPA+SWIFT"
```

## Tests

```bash
bundle install
bundle exec rake test
```

## Links

- Website: https://ibanchecker.cash
- API documentation: https://ibanchecker.cash/api-docs
- OpenAPI spec: https://ibanchecker.cash/openapi.json
- Free online tools: https://ibanchecker.cash/tools

Clients for other languages: [Python](https://pypi.org/project/ibanchecker/), [PHP](https://packagist.org/packages/ibanchecker/client), [JavaScript](https://www.npmjs.com/package/@ibanchecker/client), and an [MCP server](https://www.npmjs.com/package/@ibanchecker/mcp).

## License

MIT
