# frozen_string_literal: true

class EnsurePartyBColumnsOnContracts < ActiveRecord::Migration[6.1]
  def up
    return unless table_exists?(:contracts)
    return if column_exists?(:contracts, :party_b_id)

    add_reference :contracts, :party_b, polymorphic: true, null: false, type: :bigint, index: true
  end

  def down
    return unless table_exists?(:contracts)
    return unless column_exists?(:contracts, :party_b_id)

    remove_reference :contracts, :party_b, polymorphic: true, type: :bigint
  end
end
