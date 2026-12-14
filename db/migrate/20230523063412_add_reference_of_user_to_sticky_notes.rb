class AddReferenceOfUserToStickyNotes < ActiveRecord::Migration[6.1]
  def change
    add_reference :sticky_notes, :user, if_not_exists: true
  end
end
