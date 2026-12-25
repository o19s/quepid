# frozen_string_literal: true

module TextSearch
  extend ActiveSupport::Concern

  included do
    # Case-insensitive LIKE search across one or more columns, with the term's
    # LIKE wildcards (%, _, \) escaped. `match:` is :contains (default), :prefix or :suffix.
    scope :search_by, lambda { |term, *columns, match: :contains|
      escaped = sanitize_sql_like(term.to_s.downcase)
      pattern = case match
                when :contains then "%#{escaped}%"
                when :prefix   then "#{escaped}%"
                when :suffix   then "%#{escaped}"
                else raise ArgumentError, "unknown match: #{match.inspect}"
                end
      predicates = columns.map do |column|
        table, name = column.to_s.split('.', 2)
        unless name
          name = table
          table = table_name
        end
        Arel::Table.new(table)[name].lower.matches(pattern, '\\', true)
      end
      where(predicates.reduce(&:or))
    }
  end
end
