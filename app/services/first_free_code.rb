# frozen_string_literal: true

# The lowest "<base><nnnn>" code not yet taken in `scope`: ALI0001, ALI0002,
# ... (more digits past 9999). Used for leads (Lead.generate_code) and the
# customers lead intake creates (LeadIntake#generate_unique_code).
#
# One query reads every code starting with `base`; the free number is found
# here. The callers used to ask MySQL once per number from 0001 up, with no
# index on `code`: one full table scan per code already taken with that
# prefix. On production (2026-11-17) that was 3 s for the new-lead form's
# code preview and up to 34 s for one lead intake.
#
# `code` columns use a collation that ignores case and trailing spaces, as
# `code = ?` did, so the taken codes are compared the same way.
module FirstFreeCode
  module_function

  def call(scope, base)
    pattern = "#{scope.klass.sanitize_sql_like(base)}%"
    taken = scope.where("#{scope.klass.quoted_table_name}.code LIKE ?", pattern)
                 .pluck(:code).to_set { |code| code.to_s.upcase.rstrip }
    counter = 1
    counter += 1 while taken.include?(code_for(base, counter))
    code_for(base, counter)
  end

  def code_for(base, counter)
    "#{base}#{counter.to_s.rjust(4, '0')}"
  end
end
