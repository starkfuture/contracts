# frozen_string_literal: true

module Mcp
  # Stark: create a group (admins only). Its address, if any, receives a copy of every contract signed from
  # a template shared with the group.
  class CreateGroupController < McpBaseController
    SCHEMA = {
      name: 'create_group',
      title: 'Create Group',
      description: 'Create a group of DocuSeal users (admins only). email, optional: one address that receives ' \
                   'a copy of every contract signed from a template shared with the group. Then add people ' \
                   'with add_group_member and share templates with share_template.',
      inputSchema: {
        type: 'object',
        properties: {
          name: { type: 'string', description: 'Group name, unique in the account' },
          email: { type: 'string', description: 'Optional address for copies of signed contracts' }
        },
        required: %w[name]
      },
      annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false }
    }.freeze

    def call
      group = Stark::Groups::Group.new(account_id: current_user.account_id, name: mcp_params['name'].to_s,
                                       email: mcp_params['email'])
      authorize!(:create, group)

      return render_tool_error(group.errors.full_messages.join(', ')) unless group.save

      render_tool_result(group.slice(:id, :name, :email))
    end
  end
end
