# frozen_string_literal: true

module Mcp
  # Stark: the groups this person may see (their own; template managers and admins every group), each with
  # its members and the templates shared with it.
  class ListGroupsController < McpBaseController
    SCHEMA = {
      name: 'list_groups',
      title: 'List Groups',
      description: 'List your groups (template managers and admins: every group): name, the address that gets ' \
                   'a copy of signed contracts, your role in it, its members (member or manager) and the ' \
                   'templates shared with it. Members of a group see every contract made from its templates.',
      inputSchema: { type: 'object', properties: {} },
      annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false }
    }.freeze

    def call
      authorize!(:read, Stark::Groups::Group)

      groups = Stark::Groups::Group.accessible_by(current_ability).where(account_id: current_user.account_id)
                                   .preload(:templates, memberships: :user).order(:name)

      render_tool_result(groups.map do |g|
        mine = g.memberships.find { |m| m.user_id == current_user.id }
        { id: g.id, name: g.name, email: g.email, your_role: mine&.role,
          members: g.memberships.sort_by { |m| m.user.email }
                    .map { |m| { user_id: m.user_id, email: m.user.email, role: m.role } },
          templates: g.templates.reject(&:archived_at?).sort_by(&:name).map { |t| { id: t.id, name: t.name } } }
      end)
    end
  end
end
