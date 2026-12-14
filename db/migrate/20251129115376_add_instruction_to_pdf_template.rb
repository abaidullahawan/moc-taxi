class AddInstructionToPdfTemplate < ActiveRecord::Migration[6.1]
  def change
    add_column :pdf_templates, :instruction, :text
  end
end
