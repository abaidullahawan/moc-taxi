# frozen_string_literal: true

# The "Last added" chips under a comment field: the comments written most
# recently on that kind of record, which fill the field when clicked. These
# helpers put the lists on the page; app/assets/dashboard/comment_history.js
# draws the chips.
#
# Each form passes the records whose comments it should offer -- for a ledger,
# only the entries typed in by hand, not the ones vouchers book -- so the chips
# are things people actually wrote.
module CommentHistoryHelper
  # Up to this many distinct texts per list, newest first...
  RECENT_COMMENTS = 5
  # ...read from the newest this many rows only, so a list stays one bounded
  # query however long the table grows.
  RECENT_COMMENTS_SCAN = 500

  # Wording the app writes around what was typed. A chip offers only the typed
  # part, and nothing when nothing was typed.
  #   "A Transfer 500.0 To B | typed" -- a transfer between two parties or
  #   accounts ("B Received 500.0 From A" on its other side; payments put
  #   " <br> " or " </> " where the ledgers put " | "). Editing a transfer
  #   can stack a second one in front.
  TRANSFER_PREFIX = %r{\A.+? (?:Transfer|Received) \d+\.\d+ (?:To|From) .*?(?: \| ?| ?<br> ?| ?</> ?|\z)}m
  #   "typed || 21/10/2026" -- the entry date the ledger forms add
  DATE_SUFFIX = %r{\s*\|\|\s*\d{1,2}/\d{1,2}/\d{2,4}\s*\z}
  #   "Linked update from payment #12 (500.0)" -- written by a payment edit
  SYSTEM_TEXT = /\ALinked update from payment #/

  # { '' => [[text, 'dd Mon yyyy'], ...] }: scope's latest comments in
  # `column`. With `key` (a column such as :expense_type_id), also one list per
  # value of it, for a form whose select of that value picks the list.
  #
  # Memoised per request, so rows rendered many times -- and the templates
  # their Add buttons clone -- cost one query.
  def recent_comments(scope, key: nil, column: :comment)
    scope = scope.all
    # Tenant schemas differ, so read the columns from this tenant's schema.
    present = scope.connection.schema_cache.columns_hash(scope.table_name)
    return {} unless present.key?(column.to_s)

    key = nil unless key && present.key?(key.to_s)
    dated = present.key?('created_at')

    @recent_comments ||= {}
    @recent_comments[[scope.to_sql, key, column]] ||= begin
      history = {}
      seen = Hash.new { |h, k| h[k] = {} }
      columns = [key, column, (:created_at if dated)].compact
      scope.where.not(column => [nil, '']).reorder(id: :desc).limit(RECENT_COMMENTS_SCAN)
           .pluck(*columns).each do |row|
        row = Array(row)
        key_value = key ? row.shift.to_s : ''
        text = typed_comment(row[0])
        next if text.empty?

        ['', key_value].uniq.each do |list|
          items = history[list] ||= []
          next if items.size >= RECENT_COMMENTS || seen[list][text.downcase]

          seen[list][text.downcase] = true
          items << [text, row[1]&.strftime('%d %b %Y')]
        end
      end
      history
    end
  end

  # A comment field with its chips: the block (the field, marked
  # data: { crm_history_target: true }) and the list the chips go in, wrapped
  # in an element that carries scope's history. html_options go on the
  # wrapper, so it can take the place of the cell the field sat in.
  def crm_comment_history(scope, key: nil, column: :comment, **html_options, &block)
    data = (html_options.delete(:data) || {})
           .merge(crm_history: recent_comments(scope, key: key, column: column).to_json)
    content_tag(:div, capture(&block) + crm_comment_history_list, html_options.merge(data: data))
  end

  # Where one field's chips are drawn. Used on its own in rows whose history
  # sits on an element around them, as a section of expense entries does
  # (data-crm-history="<%= recent_comments(...).to_json %>").
  def crm_comment_history_list
    content_tag(:div, nil, class: 'crm-comment-history', hidden: true, data: { crm_history_list: true })
  end

  # What was typed, without the wording above. Also what Duplicate on a
  # transfer puts back in the form (DuplicatesTransfer), which adds the
  # wording again on Create.
  def typed_comment(text)
    text = text.to_s
    return '' if text.match?(SYSTEM_TEXT)

    text = text.sub(TRANSFER_PREFIX, '') while text.match?(TRANSFER_PREFIX) && !text.empty?
    text.sub(DATE_SUFFIX, '').squish
  end
end
