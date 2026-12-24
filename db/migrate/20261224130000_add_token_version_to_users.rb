class AddTokenVersionToUsers < ActiveRecord::Migration[8.1]
  def up
    add_column :users, :token_version, :integer, default: 0, null: false
    execute <<~SQL.squish
      UPDATE users SET reset_password_token = NULL
      WHERE reset_password_token IS NOT NULL AND reset_password_token_expires_at IS NULL
    SQL
  end

  def down
    remove_column :users, :token_version
  end
end
