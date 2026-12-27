# frozen_string_literal: true

require "json"

module IbanChecker
  # Client for the ibanchecker.cash IBAN validation API.
  #
  # Validate IBANs across 92 countries, one at a time or up to 10,000 in one
  # request, extract IBANs from free text, look up country format
  # specifications, resolve SWIFT/BIC codes and draw payment QR codes.
  #
  # Every call except country_format needs an API key; without one the API
  # answers 401 and AuthenticationError is raised. That includes lookup_bic,
  # which used to work without a key. The free key from
  # https://ibanchecker.cash/api-docs covers validate only, 100 requests a
  # month. validate_bulk, lookup_bic and payment_qr need the Basic plan or above,
  # and extract the Growth plan or above. A key whose email address has a verified
  # account at https://ibanchecker.cash/dashboard can try the calls its plan
  # lacks (validate_bulk up to 10 IBANs, extract up to 5,000 characters per
  # call). A call outside the key's plan gets a 403 with error_code
  # "PLAN_REQUIRED", raised as APIError; its #response carries required_plan
  # and upgrade_url.
  #
  # country_format works without a key. It is limited to 100 requests an hour
  # per IP, with or without one; that hourly limit applies to country_format
  # only. The monthly quota is shared by all keys of the same email address.
  #
  #   client = IbanChecker::Client.new(ENV["IBANCHECKER_API_KEY"])   # or .new("iban_your_key")
  #   result = client.validate("DE89 3704 0044 0532 0130 00")
  #   puts "#{result.bank_name} #{result.bic}" if result.valid?
  class Client
    DEFAULT_BASE_URL = "https://ibanchecker.cash/api/v1"

    ERRORS_BY_STATUS = {
      400 => BadRequestError,
      401 => AuthenticationError,
      404 => NotFoundError,
      429 => RateLimitError
    }.freeze

    # Everything outside the unreserved set of RFC 3986 is percent-encoded
    # before it goes into a path segment.
    RESERVED = /[^A-Za-z0-9\-._~]/.freeze

    attr_reader :base_url

    def initialize(api_key = nil, base_url: DEFAULT_BASE_URL, timeout: 10.0, transport: nil)
      key = api_key.to_s
      @api_key = key.empty? ? nil : key
      @base_url = base_url.to_s.sub(%r{/+\z}, "")
      @transport = transport || Transport::NetHttp.new(timeout: timeout)
    end

    # Validate a single IBAN.
    #
    # A malformed IBAN is not an error: the result comes back with +valid?+
    # false and an +error+ plus +error_code+ explaining why.
    #
    # Needs an API key; the free key covers it. Counts one request.
    def validate(iban)
      ValidationResult.from_api(request("POST", "/validate", "iban" => iban.to_s))
    end

    # Validate a list of IBANs in one request. Results come back in the same
    # order as the input.
    #
    # One call takes 500 IBANs on the Basic plan, 2,500 on Starter and 10,000 on
    # Growth and Enterprise, or 10 on the trial of a key with a verified
    # account. Counts one request per IBAN.
    #
    # An idempotency key makes a retry safe: the same key with the same list is
    # answered again within 24 hours without using more requests. It is 16 to
    # 128 visible ASCII characters, such as SecureRandom.uuid.
    def validate_bulk(ibans, idempotency_key: nil)
      headers = idempotency_key ? { "Idempotency-Key" => idempotency_key.to_s } : {}
      BatchResult.from_api(
        request("POST", "/validate/bulk", { "ibans" => Array(ibans).map(&:to_s) }, headers)
      )
    end

    # Draw the EPC payment QR code (GiroCode) for a SEPA account and return the
    # image as a binary string: an SVG, or a PNG with format: "png".
    #
    # +name+ is the beneficiary. +amount+ is in euros, as a number or a string.
    # +reference+ is free text and +structured_reference+ an ISO 11649 reference
    # (RF...); a code carries one of the two. +bic+ is needed for an account
    # outside the EEA whose bank the API does not hold. +purpose+ is a purpose
    # code of up to four characters, +info+ a note to the payer, and +size+ the
    # width in pixels, 128 to 2048.
    #
    # Needs an API key on the Basic plan or above, or a trial for a key with a
    # verified account. Counts one request; a refused field raises
    # BadRequestError and counts none. Nothing is stored.
    def payment_qr(iban, name, amount: nil, reference: nil, structured_reference: nil,
                   bic: nil, purpose: nil, info: nil, format: "svg", size: 512)
      payload = {
        "iban" => iban.to_s,
        "name" => name.to_s,
        "amount" => amount_for(amount),
        "reference" => reference,
        "structured_reference" => structured_reference,
        "bic" => bic,
        "purpose" => purpose,
        "info" => info,
        "format" => format.to_s,
        "size" => size
      }.compact
      send_request("POST", "/qr", payload, "Accept" => "image/svg+xml, image/png, application/json").body.to_s.b
    end

    # Scan free text (emails, invoices) for IBAN-shaped strings and validate
    # each candidate. Up to 50,000 characters per request.
    #
    # Needs an API key on the Growth plan or above, or a trial of up to 5,000
    # characters per call for a key with a verified account. Counts one request
    # per IBAN found, with at least one per call.
    def extract(text)
      BatchResult.from_api(request("POST", "/extract", "text" => text.to_s))
    end

    # The IBAN format specification for an ISO 3166-1 alpha-2 country code,
    # for example "DE".
    #
    # Named country_format rather than format because Kernel#format is
    # sprintf, and shadowing it inside this class would be a trap.
    #
    # The only call that works without a key. Limited to 100 requests an hour
    # per IP, with or without one.
    def country_format(country)
      FormatSpec.from_api(request("GET", "/formats/#{escape(country.to_s.downcase)}"))
    end

    # Resolve an 8 or 11 character ISO 9362 BIC to a bank record.
    #
    # Needs an API key on the Basic plan or above, or a trial for a key with a
    # verified account. Without a key the API answers 401 and
    # AuthenticationError is raised; it no longer works keyless. Counts one
    # request.
    def lookup_bic(bic)
      BankRecord.from_api(request("GET", "/swift/#{escape(bic.to_s.upcase)}"))
    end

    private

    # JSON.generate writes a BigDecimal as "0.499e2", which is not an amount.
    def amount_for(amount)
      defined?(BigDecimal) && amount.is_a?(BigDecimal) ? amount.to_s("F") : amount
    end

    def request(method, path, payload = nil, extra_headers = {})
      response = send_request(method, path, payload, extra_headers)
      raw = response.body.to_s
      data = parse(raw)
      return data if data

      raise APIError.new(
        raw.strip.empty? ? "The API returned an empty body" : "The API returned a body that is not a JSON object",
        status: response.status.to_i
      )
    end

    # Returns the transport's response, or raises when its status is an error.
    def send_request(method, path, payload, extra_headers)
      headers = {
        "Accept" => "application/json",
        "User-Agent" => "ibanchecker-ruby/#{VERSION}"
      }.merge(extra_headers)
      headers["Authorization"] = "Bearer #{@api_key}" if @api_key

      body = nil
      if payload
        body = JSON.generate(payload)
        headers["Content-Type"] = "application/json"
      end

      response = @transport.call(method, @base_url + path, headers, body)
      status = response.status.to_i
      raise error_for(status, parse(response.body.to_s)) if status >= 400

      response
    end

    # Returns the decoded object, or nil when the body was empty, unparseable
    # or not a JSON object. The caller decides what that means: on an error
    # status it just means there is no message to quote.
    def parse(raw)
      return nil if raw.strip.empty?

      decoded = JSON.parse(raw)
      decoded.is_a?(Hash) ? decoded : nil
    rescue JSON::ParserError
      nil
    end

    def error_for(status, data)
      message = data && data["error"].is_a?(String) ? data["error"] : "HTTP #{status}"
      code = data && data["error_code"].is_a?(String) ? data["error_code"] : nil

      ERRORS_BY_STATUS.fetch(status, APIError).new(
        message, status: status, error_code: code, response: data
      )
    end

    def escape(value)
      value.gsub(RESERVED) { |char| char.each_byte.map { |byte| format("%%%02X", byte) }.join }
    end
  end
end
