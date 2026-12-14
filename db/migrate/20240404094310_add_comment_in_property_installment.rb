class AddCommentInPropertyInstallment < ActiveRecord::Migration[6.1]
  def change
    add_column :property_installments, :comment, :text
  end
end
