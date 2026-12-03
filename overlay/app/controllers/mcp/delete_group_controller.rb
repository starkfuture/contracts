# frozen_string_literal: true

module Mcp
  # Stark: delete a group (admins only). Its members lose access to the contracts of its templates; the
  # templates and contracts themselves are untouched.
  class DeleteGroupController < McpBaseController
    SCHEMA = {
      name: 'delete_group',
      title: 'Delete Group',
      description: 'Delete a group (admins only). Its members stop seeing the contracts of its templates; no ' \
                   'template or contract is deleted.',
      inputSchema: {
        type: 'object',
        properties: { group_id: { type: 'integer', description: 'Group identifier, from list_groups' } },
        required: %w[group_id]
      },
      annotations: { readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false }
    }.freeze

    def call
      group = Stark::Groups::Group.accessible_by(current_ability).find(mcp_params['group_id'])
      authorize!(:destroy, group)

      group.destroy!

      render_tool_result(id: group.id, name: group.name, deleted: true)
    end
  end
end
