class AddDsPrefixToPosSettings < ActiveRecord::Migration[6.1]
  def change
    add_column :pos_settings, :ds_prefix, :string
  end
end
