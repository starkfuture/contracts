# frozen_string_literal: true

module Mcp
  # Stark: take a user out of a group. From then on they see only their own contracts of its templates.
  class RemoveGroupMemberController < McpBaseController
    SCHEMA = {
      name: 'remove_group_member',
      title: 'Remove Group Member',
      description: 'Take a user out of a group: at once they stop seeing other people\'s contracts of its ' \
                   'templates (they keep the ones they sent). Admins, and the group\'s managers for members.',
      inputSchema: {
        type: 'object',
        properties: {
          group_id: { type: 'integer', description: 'Group identifier, from list_groups' },
          user_id: { type: 'integer', description: 'User identifier, from list_groups' }
        },
        required: %w[group_id user_id]
      },
      annotations: { readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false }
    }.freeze

    def call
      group = Stark::Groups::Group.accessible_by(current_ability).find(mcp_params['group_id'])
      authorize!(:read, group)
      membership = group.memberships.find_by!(user_id: mcp_params['user_id'])
      authorize!(:destroy, membership)

      membership.destroy!

      render_tool_result(group_id: group.id, user_id: membership.user_id, removed: true)
    end
  end
end
