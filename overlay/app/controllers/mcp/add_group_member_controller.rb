# frozen_string_literal: true

module Mcp
  # Stark: add a DocuSeal user to a group, or change their role in it. A group's managers add members;
  # only admins make managers or change a role.
  class AddGroupMemberController < McpBaseController
    SCHEMA = {
      name: 'add_group_member',
      title: 'Add Group Member',
      description: 'Add a DocuSeal user (by email) to a group as member (default) or manager, or change their ' \
                   'role. Admins, and the group\'s managers for members; only admins make managers.',
      inputSchema: {
        type: 'object',
        properties: {
          group_id: { type: 'integer', description: 'Group identifier, from list_groups' },
          email: { type: 'string', description: 'Email of the DocuSeal user' },
          role: { type: 'string', enum: Stark::Groups::ROLES, description: 'member (default) or manager' }
        },
        required: %w[group_id email]
      },
      annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false }
    }.freeze

    def call
      group = Stark::Groups::Group.accessible_by(current_ability).find(mcp_params['group_id'])
      # Each change asks its own question below; this one satisfies check_authorization on early answers.
      authorize!(:read, group)
      role = mcp_params['role'].presence || Stark::Groups::MEMBER
      return render_tool_error("role must be one of #{Stark::Groups::ROLES.join(', ')}") unless role.in?(Stark::Groups::ROLES)

      user = User.where(account_id: group.account_id).active.where.not(role: 'integration')
                 .find_by(email: mcp_params['email'].to_s.strip.downcase)
      return render_tool_error('No active DocuSeal user has that email. An admin can invite_user first.') unless user

      membership = group.memberships.find_or_initialize_by(user:)
      authorize!(:update, membership) if membership.persisted? && membership.role != role
      membership.role = role
      authorize!(:create, membership) if membership.new_record?

      membership.save!

      render_tool_result(group_id: group.id, group: group.name, user_id: user.id, email: user.email, role: membership.role)
    end
  end
end
