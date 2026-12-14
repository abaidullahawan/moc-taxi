# frozen_string_literal: true

module V2
  module Concerns
    # The lead board (/leads/board): one column per lead status, one card per
    # lead, cards dragged between columns to change a lead's status (Trello
    # style). Included in V2::Zerobase::LeadsController, so it runs behind the
    # same `leads` permission and role scope as the list.
    #
    # Ordering. A card's rank is COALESCE(board_position, -id), ascending:
    # leads nobody has dragged sort newest first, and a dropped card is given
    # the midpoint of its two neighbours' ranks. Columns hold thousands of
    # leads, so a move touches one row rather than renumbering the column; only
    # when two neighbours get too close to split is the column renumbered.
    # board_position is the add_board_positions_to_leads migration. A tenant
    # without it still gets a working board, ordered newest first, where a move
    # changes the status but not the order.
    module LeadBoard
      extend ActiveSupport::Concern

      BOARD_PAGE_SIZE = 30
      BOARD_RANK_SQL = 'COALESCE(leads.board_position, -leads.id)'
      BOARD_MIN_GAP = BigDecimal('0.000001')
      # The "No status" column. Leads can be dragged out of it, not into it.
      BOARD_NO_STATUS = 'none'

      included do
        helper_method :board_status_tone
      end

      # GET /leads/board
      def board
        @board_scope = board_filtered_scope
        @board_statuses = board_statuses
        @board_counts = @board_scope.group(:lead_status_id).count
        @board_cards = board_statuses_with_keys.to_h do |key, status_id|
          [key, board_cards_for(status_id, 0)]
        end
        @board_follow_up_counts = board_follow_up_counts(@board_cards.values.flatten)
        @board_can_move = check_can_update(@module_permission)
        @board_can_reorder = @board_can_move && board_can_reorder_columns?
        @board_agents = assignable_agent_users_for_leads_index
        @lead_projects = LeadProject.order(:title)
        @lead_sources = LeadSource.order(:title)

        render 'v2/zerobase/leads/board'
      end

      # GET /leads/board_cards?status=<id|none>&offset=<n>&q[...]
      # The next page of one column, as card markup.
      def board_cards
        @board_scope = board_filtered_scope
        status_id = params[:status] == BOARD_NO_STATUS ? nil : params[:status].to_i
        offset = params[:offset].to_i.clamp(0, 1_000_000)
        cards = board_cards_for(status_id, offset)
        @board_follow_up_counts = board_follow_up_counts(cards)
        @board_can_move = check_can_update(@module_permission)

        response.set_header('X-Board-More', (cards.size == BOARD_PAGE_SIZE ? '1' : '0'))
        render partial: 'v2/zerobase/leads/board/card', collection: cards, as: :lead, layout: false
      end

      # PATCH /v2/<type>/leads/:id/move_card
      # params: lead_status_id, before_id (card above the drop), after_id (card below)
      def move_card
        unless check_can_update(@module_permission)
          return render json: { ok: false, error: 'You do not have permission to move leads.' }, status: :forbidden
        end

        lead = get_leads_scope_for_role.find_by(id: params[:id])
        status = LeadStatus.find_by(id: params[:lead_status_id])
        return render json: { ok: false, error: 'That lead is no longer on the board.' }, status: :not_found unless lead
        return render json: { ok: false, error: 'Choose a status column to move the lead to.' }, status: :unprocessable_entity unless status

        lead.board_position = board_rank_between(lead, status.id) if board_positions_ready?
        lead.lead_status_id = status.id
        # Not #update: a lead with legacy data that fails validation (a code
        # clash, an assignee since deleted) must still move. save(validate:
        # false) keeps PaperTrail and the callbacks, unlike update_column.
        lead.save(validate: false)

        render json: { ok: true, id: lead.id, lead_status_id: status.id, status_title: status.title }
      end

      # PATCH /v2/<type>/leads/reorder_board_columns  params: status_ids[]
      def reorder_board_columns
        unless check_can_update(@module_permission) && board_can_reorder_columns?
          return render json: { ok: false, error: 'Only an admin can reorder the columns.' }, status: :forbidden
        end
        unless LeadStatus.column_names.include?('position')
          return render json: { ok: false, error: 'Column order is not available yet on this company.' }, status: :unprocessable_entity
        end

        ids = Array(params[:status_ids]).map(&:to_i).uniq
        statuses = LeadStatus.where(id: ids).index_by(&:id)
        ids.each_with_index do |id, index|
          statuses[id]&.update_column(:position, index + 1)
        end

        render json: { ok: true }
      end

      private

      def board_filtered_scope
        q = params[:q].respond_to?(:to_unsafe_h) ? params[:q].to_unsafe_h : {}
        get_leads_scope_for_role.ransack(q.slice(*%w[name_or_code_cont assigned_to_id_eq lead_project_id_eq lead_source_id_eq])).result
      end

      def board_statuses
        if LeadStatus.column_names.include?('position')
          LeadStatus.order(Arel.sql('lead_statuses.position IS NULL, lead_statuses.position, lead_statuses.id')).to_a
        else
          LeadStatus.order(:id).to_a
        end
      end

      # [[column key, lead_status_id]] in board order. "No status" leads first,
      # and only when there are any, since nothing can be dropped there.
      def board_statuses_with_keys
        keys = @board_statuses.map { |s| [s.id.to_s, s.id] }
        @board_counts[nil].to_i.positive? ? [[BOARD_NO_STATUS, nil]] + keys : keys
      end

      def board_cards_for(status_id, offset)
        @board_scope.where(lead_status_id: status_id)
                    .includes(:lead_project, :lead_source, :assigned_user, :contact)
                    .order(Arel.sql(board_order_sql))
                    .offset(offset)
                    .limit(BOARD_PAGE_SIZE)
                    .to_a
      end

      def board_order_sql
        board_positions_ready? ? "#{BOARD_RANK_SQL} ASC, leads.id DESC" : 'leads.id DESC'
      end

      def board_follow_up_counts(leads)
        return {} if leads.empty?

        FollowUp.where(followable_type: 'Lead', followable_id: leads.map(&:id)).group(:followable_id).count
      end

      def board_positions_ready?
        Lead.column_names.include?('board_position')
      end

      # Reordering columns changes the board for everyone in the company.
      def board_can_reorder_columns?
        current_user.super_admin? || current_user.admin? || current_user.developer?
      end

      def board_rank(lead)
        lead.board_position.nil? ? BigDecimal(-lead.id) : BigDecimal(lead.board_position.to_s)
      end

      # Every lead in the column, not only the ones this user can see: ranks
      # are shared, so a card must land between its true neighbours or it
      # would jump past someone else's lead the next time the board loads.
      def board_column(status_id, lead)
        Lead.where(lead_status_id: status_id).where.not(id: lead.id)
      end

      # The rank that puts `lead` directly below params[:before_id] (or, when
      # it was dropped at the top, directly above params[:after_id]).
      def board_rank_between(lead, status_id, rebalanced: false)
        column = board_column(status_id, lead)
        before = column.find_by(id: params[:before_id]) if params[:before_id].present?
        after = column.find_by(id: params[:after_id]) if params[:after_id].present?

        if before
          lo = board_rank(before)
          nxt = column.where("#{BOARD_RANK_SQL} > :r OR (#{BOARD_RANK_SQL} = :r AND leads.id < :id)", r: lo, id: before.id)
                      .order(Arel.sql("#{BOARD_RANK_SQL} ASC, leads.id DESC")).first
          hi = nxt ? board_rank(nxt) : lo + 1
        elsif after
          hi = board_rank(after)
          prv = column.where("#{BOARD_RANK_SQL} < :r OR (#{BOARD_RANK_SQL} = :r AND leads.id > :id)", r: hi, id: after.id)
                      .order(Arel.sql("#{BOARD_RANK_SQL} DESC, leads.id ASC")).first
          lo = prv ? board_rank(prv) : hi - 1
        else
          first = column.order(Arel.sql("#{BOARD_RANK_SQL} ASC, leads.id DESC")).first
          return first ? board_rank(first) - 1 : BigDecimal(-lead.id)
        end

        if hi - lo < BOARD_MIN_GAP && !rebalanced
          board_rebalance!(status_id, lead)
          return board_rank_between(lead, status_id, rebalanced: true)
        end

        (lo + hi) / 2
      end

      # Renumber a column 1 apart, keeping its order. Ranks start at -max(id) so
      # leads created afterwards (rank -id) still arrive at the top.
      def board_rebalance!(status_id, lead)
        ids = board_column(status_id, lead).order(Arel.sql("#{BOARD_RANK_SQL} ASC, leads.id DESC")).pluck(:id)
        base = -Lead.unscoped.maximum(:id).to_i
        ids.each_slice(500).with_index do |slice, s|
          cases = slice.each_with_index.map { |id, i| "WHEN #{id.to_i} THEN #{base + (s * 500) + i}" }.join(' ')
          Lead.unscoped.where(id: slice).update_all(Arel.sql("board_position = CASE id #{cases} END"))
        end
      end

      # The colour of a column's stripe and count, from what the status means.
      def board_status_tone(title)
        case title.to_s.downcase
        when /closed|won|token|sold|booked/ then 'success'
        when /dead|lost|junk|not interested/ then 'danger'
        # Before the next line, or "Not Attended" would read as "Attended".
        when /power off|not reachable|not attended|no answer|busy/ then 'muted'
        when /follow|visit|attended|meeting/ then 'warning'
        else 'accent'
        end
      end
    end
  end
end
