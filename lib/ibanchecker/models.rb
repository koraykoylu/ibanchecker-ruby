# frozen_string_literal: true

module IbanChecker
  # One segment of a country's BBAN, in the order it appears in the IBAN.
  class BbanField
    attr_reader :label, :length, :type, :description

    # The untouched field object from the API response.
    attr_reader :raw

    def initialize(label: nil, length: nil, type: nil, description: nil, raw: {})
      @label = label
      @length = length
      @type = type
      @description = description
      @raw = raw
    end

    def self.from_api(data)
      new(
        label: data["label"],
        length: data["length"],
        type: data["type"],
        description: data["description"],
        raw: data
      )
    end
  end

  # The bank's logo as the ibanchecker.cash result card shows it. The logos are
  # the banks' trademarks, provided to identify the bank.
  #
  # +on_light+ is drawn on a light background and +on_dark+ on a dark one (the
  # same URL when one file reads on both). When +dark_needs_light_backing+ is
  # true, +on_dark+ has no dark variant and should sit on a light chip.
  # +format+ is "svg", "png" or "webp".
  class BankLogo
    attr_reader :on_light, :on_dark, :dark_needs_light_backing, :format

    # The untouched logo object from the API response.
    attr_reader :raw

    def initialize(on_light:, on_dark:, dark_needs_light_backing:, format:, raw: {})
      @on_light = on_light
      @on_dark = on_dark
      @dark_needs_light_backing = dark_needs_light_backing
      @format = format
      @raw = raw
    end

    # nil when the API holds no verified logo for the bank.
    def self.from_api(data)
      return nil unless data.is_a?(Hash) && !data.empty?

      new(
        on_light: data["on_light"],
        on_dark: data["on_dark"],
        dark_needs_light_backing: data["dark_needs_light_backing"] == true,
        format: data["format"],
        raw: data
      )
    end
  end

  # One thing to read before paying the account.
  #
  # +code+ is "BANK_MERGED", "BANK_CLOSED", "BANK_CODE_WITHDRAWN",
  # "BANK_NOTICE", "SORT_CODE_MISMATCH" or "NATIONAL_CHECK_FAILED".
  # +successor+ is the bank that took over and +source+ the address the notice
  # comes from; each is nil when none is held.
  class PaymentWarning
    attr_reader :code, :message, :successor, :source

    # The untouched warning object from the API response.
    attr_reader :raw

    def initialize(code: nil, message: nil, successor: nil, source: nil, raw: {})
      @code = code
      @message = message
      @successor = successor
      @source = source
      @raw = raw
    end

    def self.from_api(data)
      new(
        code: data["code"],
        message: data["message"],
        successor: data["successor"],
        source: data["source"],
        raw: data
      )
    end
  end

  # The bank's standing and the warnings a payer should read. None of it changes
  # +valid?+, and it does not say whether the account exists or whose it is.
  #
  # +bank_status+ is "active", "merged" or "closed", and nil when no bank is held
  # for the code. +bank_code_withdrawn+ is true when the national register has
  # withdrawn the bank code while the institution goes on.
  class PaymentCheck
    attr_reader :bank_status, :bank_code_withdrawn, :warnings

    # The untouched object from the API response.
    attr_reader :raw

    def initialize(bank_status: nil, bank_code_withdrawn: nil, warnings: [], raw: {})
      @bank_status = bank_status
      @bank_code_withdrawn = bank_code_withdrawn
      @warnings = warnings
      @raw = raw
    end

    def self.from_api(data)
      return nil unless data.is_a?(Hash) && !data.empty?

      rows = data["warnings"]
      new(
        bank_status: data["bank_status"],
        bank_code_withdrawn: data["bank_code_withdrawn"],
        warnings: rows.is_a?(Array) ? rows.select { |row| row.is_a?(Hash) }.map { |row| PaymentWarning.from_api(row) } : [],
        raw: data
      )
    end
  end

  # The bank's place in the EPC registers on the day of the call: SEPA Credit
  # Transfer, SEPA Instant, the two direct debit schemes, and readiness to answer
  # Verification of Payee requests. A flag is nil when it is not known, and all
  # five are nil for a bank that has closed or merged.
  class SchemeParticipation
    attr_reader :sct, :sct_inst, :sdd_core, :sdd_b2b, :vop

    # The untouched object from the API response.
    attr_reader :raw

    def initialize(sct: nil, sct_inst: nil, sdd_core: nil, sdd_b2b: nil, vop: nil, raw: {})
      @sct = sct
      @sct_inst = sct_inst
      @sdd_core = sdd_core
      @sdd_b2b = sdd_b2b
      @vop = vop
      @raw = raw
    end

    def self.from_api(data)
      return nil unless data.is_a?(Hash) && !data.empty?

      new(
        sct: data["sct"],
        sct_inst: data["sct_inst"],
        sdd_core: data["sdd_core"],
        sdd_b2b: data["sdd_b2b"],
        vop: data["vop"],
        raw: data
      )
    end
  end

  # The result of validating one IBAN.
  #
  # +valid?+ is the primary flag. When it is false only +iban+, +formatted+,
  # +country+, +country_name+, +error+ and +error_code+ are populated.
  #
  # +valid?+ is the only predicate method here because it is the only field
  # that is always a boolean. +sepa+ and +national_check_valid+ can each be
  # nil, so they are plain readers and nil means "not known for this IBAN".
  #
  # +payment_check+ comes with the Basic plan and above and +schemes+ with the
  # Starter plan and above. Both are nil below those plans, on trial calls and on
  # an invalid IBAN, and +schemes+ also when the bank is not in the directory.
  class ValidationResult
    ATTRIBUTES = %i[
      iban formatted check_digits bban country country_name
      bank_name bank_type bic bank_city bank_logo bank_code branch_code account_number
      national_check_valid currency currency_name transfer_type sepa flag
      payment_check schemes error error_code
    ].freeze

    attr_reader(*ATTRIBUTES)

    # The untouched response body.
    attr_reader :raw

    def initialize(valid:, iban:, raw: {}, **rest)
      @valid = valid
      @iban = iban
      @raw = raw
      ATTRIBUTES.each do |name|
        next if name == :iban

        instance_variable_set("@#{name}", rest[name])
      end
    end

    # True when the IBAN passes the ISO 13616 check digit, the country's
    # length and the country's BBAN structure.
    def valid?
      @valid
    end

    def self.from_api(data)
      new(
        valid: data["valid"] == true,
        iban: data["iban"].to_s,
        formatted: data["formatted"],
        check_digits: data["check_digits"],
        bban: data["bban"],
        country: data["country"],
        country_name: data["country_name"],
        bank_name: data["bank_name"],
        bank_type: data["bank_type"],
        bic: data["bic"],
        bank_city: data["bank_city"],
        bank_logo: BankLogo.from_api(data["bank_logo"]),
        bank_code: data["bank_code"],
        branch_code: data["branch_code"],
        account_number: data["account_number"],
        national_check_valid: data["national_check_valid"],
        currency: data["currency"],
        currency_name: data["currency_name"],
        transfer_type: data["transfer_type"],
        sepa: data["sepa"],
        flag: data["flag"],
        payment_check: PaymentCheck.from_api(data["payment_check"]),
        schemes: SchemeParticipation.from_api(data["schemes"]),
        error: data["error"],
        error_code: data["error_code"],
        raw: data
      )
    end

    # Kept short on purpose: the default would print the whole raw body, which
    # makes an irb session unreadable.
    def inspect
      detail = valid? ? "valid #{bank_name || 'bank not in directory'}" : "invalid #{error_code}"
      "#<#{self.class} #{iban} #{detail}>"
    end
  end

  # The result of a bulk validation or a text extraction.
  #
  # The object is enumerable: iterating it walks the per-IBAN results in input
  # order. +count+ is the API's own count rather than Enumerable#count, so use
  # +results.count { ... }+ if you want the block form.
  class BatchResult
    include Enumerable

    attr_reader :count, :valid_count, :invalid_count, :results

    # The untouched response body.
    attr_reader :raw

    def initialize(count: 0, valid_count: 0, invalid_count: 0, results: [], raw: {})
      @count = count
      @valid_count = valid_count
      @invalid_count = invalid_count
      @results = results
      @raw = raw
    end

    def each(&block)
      @results.each(&block)
    end

    def size
      @results.size
    end

    def self.from_api(data)
      rows = data["results"]
      results = rows.is_a?(Array) ? rows.select { |row| row.is_a?(Hash) }.map { |row| ValidationResult.from_api(row) } : []

      new(
        count: data["count"] || 0,
        valid_count: data["valid_count"] || 0,
        invalid_count: data["invalid_count"] || 0,
        results: results,
        raw: data
      )
    end
  end

  # The IBAN format specification for one country.
  class FormatSpec
    attr_reader :country_code, :country_name, :length, :currency, :currency_name,
                :sepa, :swift, :format_string, :example, :bban_fields

    # The untouched response body.
    attr_reader :raw

    def initialize(bban_fields: [], raw: {}, **rest)
      @bban_fields = bban_fields
      @raw = raw
      %i[country_code country_name length currency currency_name sepa swift
         format_string example].each do |name|
        instance_variable_set("@#{name}", rest[name])
      end
    end

    def self.from_api(data)
      fields = data["bban_fields"]
      bban_fields = fields.is_a?(Array) ? fields.select { |f| f.is_a?(Hash) }.map { |f| BbanField.from_api(f) } : []

      new(
        country_code: data["country_code"],
        country_name: data["country_name"],
        length: data["length"],
        currency: data["currency"],
        currency_name: data["currency_name"],
        sepa: data["sepa"],
        swift: data["swift"],
        format_string: data["format_string"],
        example: data["example"],
        bban_fields: bban_fields,
        raw: data
      )
    end
  end

  # The registered office as a public register gives it. +address+ is the whole
  # address on one line, and +source+ is "gleif", or "giava" for Banca d'Italia's
  # register. For a foreign bank's branch it can be the bank's office abroad.
  class RegisteredOffice
    attr_reader :address, :postal_code, :city, :country_code, :source

    # The untouched object from the API response.
    attr_reader :raw

    def initialize(address: nil, postal_code: nil, city: nil, country_code: nil, source: nil, raw: {})
      @address = address
      @postal_code = postal_code
      @city = city
      @country_code = country_code
      @source = source
      @raw = raw
    end

    def self.from_api(data)
      return nil unless data.is_a?(Hash) && !data.empty?

      new(
        address: data["address"],
        postal_code: data["postal_code"],
        city: data["city"],
        country_code: data["country_code"],
        source: data["source"],
        raw: data
      )
    end
  end

  # The group a bank belongs to.
  class ParentCompany
    attr_reader :name, :legal_name, :country_code, :country_name, :lei

    # The untouched object from the API response.
    attr_reader :raw

    def initialize(name: nil, legal_name: nil, country_code: nil, country_name: nil, lei: nil, raw: {})
      @name = name
      @legal_name = legal_name
      @country_code = country_code
      @country_name = country_name
      @lei = lei
      @raw = raw
    end

    def self.from_api(data)
      return nil unless data.is_a?(Hash) && !data.empty?

      new(
        name: data["name"],
        legal_name: data["legal_name"],
        country_code: data["country_code"],
        country_name: data["country_name"],
        lei: data["lei"],
        raw: data
      )
    end
  end

  # The institution behind a SWIFT/BIC code. +parent_company+ is nil when no
  # parent is held, which does not mean the bank is independent.
  class BankRecord
    ATTRIBUTES = %i[
      bic bic8 bank_code country_code location_code branch_code
      bank_name bank_logo city country_name sepa type status
      address postal_code schemes lei lei_lapsed_since registered_office parent_company
    ].freeze

    attr_reader(*ATTRIBUTES)

    # The untouched response body.
    attr_reader :raw

    def initialize(raw: {}, **rest)
      @raw = raw
      ATTRIBUTES.each { |name| instance_variable_set("@#{name}", rest[name]) }
    end

    def self.from_api(data)
      new(
        bic: data["bic"],
        bic8: data["bic8"],
        bank_code: data["bank_code"],
        country_code: data["country_code"],
        location_code: data["location_code"],
        branch_code: data["branch_code"],
        bank_name: data["bank_name"],
        bank_logo: BankLogo.from_api(data["bank_logo"]),
        city: data["city"],
        country_name: data["country_name"],
        sepa: data["sepa"],
        type: data["type"],
        status: data["status"],
        address: data["address"],
        postal_code: data["postal_code"],
        schemes: SchemeParticipation.from_api(data["schemes"]),
        lei: data["lei"],
        lei_lapsed_since: data["lei_lapsed_since"],
        registered_office: RegisteredOffice.from_api(data["registered_office"]),
        parent_company: ParentCompany.from_api(data["parent_company"]),
        raw: data
      )
    end
  end
end
