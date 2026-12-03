# frozen_string_literal: true

# Groups (Stark::Groups): named sets of DocuSeal users, each a member or a manager, with an optional address
# that receives a copy of every contract signed from a template shared with the group. Deleting a group, a
# user or a template removes what hangs from it.
class StarkCreateGroups < ActiveRecord::Migration[8.1]
  def change
    create_table :stark_groups do |t|
      t.references :account, null: false, foreign_key: { on_delete: :cascade }
      t.string :name, null: false
      t.string :email
      t.timestamps
      t.index %i[account_id name], unique: true
    end

    create_table :stark_group_memberships do |t|
      t.references :group, null: false, foreign_key: { to_table: :stark_groups, on_delete: :cascade }
      t.references :user, null: false, foreign_key: { on_delete: :cascade }
      t.string :role, null: false, default: 'member'
      t.timestamps
      t.index %i[group_id user_id], unique: true
    end

    create_table :stark_template_group_shares do |t|
      t.references :template, null: false, foreign_key: { on_delete: :cascade }
      t.references :group, null: false, foreign_key: { to_table: :stark_groups, on_delete: :cascade }
      t.timestamps
      t.index %i[template_id group_id], unique: true
    end
  end
end
