class FixDeletedAtDefaultOnStaffs < ActiveRecord::Migration[6.1]
  def change
        change_column_default :staffs, :deleted_at, from: -> { 'CURRENT_TIMESTAMP' }, to: nil
  end
end
