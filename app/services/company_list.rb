# frozen_string_literal: true

# users.company_list -- the [label, company_type] pairs behind the navbar's
# company switcher -- read and rewritten by the System Operator company pages.
#
# The column is JSON, but rows hold a JSON *string* whose contents are JSON
# (see ApplicationController#company_switch_options), plus "" and hand-typed
# text. Rows that do not parse to a list are left alone.
module CompanyList
  module_function

  def parse(raw)
    list = raw.is_a?(String) ? JSON.parse(raw) : raw
    list = JSON.parse(list) if list.is_a?(String)
    list.is_a?(Array) ? list.select { |pair| pair.is_a?(Array) && pair.size >= 2 } : nil
  rescue JSON::ParserError
    nil
  end

  # Yields each user's list that names `company_type`; the block returns the
  # new list, which is written back in the same double-encoded form. Plain SQL
  # on `conn` so it joins the caller's transaction.
  def each_containing(conn, company_type)
    pattern = conn.quote("%#{company_type}%")
    conn.select_rows("SELECT id, company_list FROM users WHERE company_list LIKE #{pattern}").each do |id, raw|
      list = parse(raw)
      next unless list&.any? { |pair| pair[1].to_s == company_type }

      updated = yield(list)
      conn.update("UPDATE users SET company_list = #{conn.quote(updated.to_json.to_json)} WHERE id = #{id.to_i}")
    end
  end
end
