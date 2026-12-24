class CreateMcpCalls < ActiveRecord::Migration[8.1]
  def change
    create_table :mcp_calls do |t|
      t.string :client, null: false
      t.string :tool, null: false
      t.string :outcome, null: false
      t.string :error_type, null: false, default: ""
      t.integer :duration_ms, null: false
      t.datetime :created_at, null: false, index: true
    end
  end
end
