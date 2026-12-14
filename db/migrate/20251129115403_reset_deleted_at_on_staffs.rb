class ResetDeletedAtOnStaffs < ActiveRecord::Migration[6.1]
  def up
    # Make sure Staff model is loaded
    Staff.unscoped.update_all(deleted_at: nil)
  end

  def down
    # no rollback (once reset to nil, can't restore old values)
  end
end
