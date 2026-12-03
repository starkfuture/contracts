# frozen_string_literal: true

module Mcp
  # Stark: share a template with the company or make it private (as Stark::TemplateVisibilityController:
  # template_manager and admin), and/or set the groups it is shared with (as Stark::TemplateGroupsController:
  # template managers and admins with any group, a group's managers with the templates they wrote).
  # Every change is authorized before anything is saved.
  class ShareTemplateController < McpBaseController
    SCHEMA = {
      name: 'share_template',
      title: 'Share Template',
      description: 'Share a template with everyone in the company or make it private to its author again ' \
                   '(shared; template managers and admins), and/or set the groups it is shared with (groups: ' \
                   'the complete list of group ids, [] for none; from list_groups). Members of a group can ' \
                   'send the template and see every contract made from it. Template managers and admins share ' \
                   'with any group; a group manager shares the templates they wrote with the groups they manage.',
      inputSchema: {
        type: 'object',
        properties: {
          template_id: { type: 'integer', description: 'Template identifier' },
          shared: { type: 'boolean', description: 'true to share with the company, false to make private' },
          groups: { type: 'array', items: { type: 'integer' },
                    description: 'Every group the template should be shared with; groups not listed stop having it' }
        },
        required: %w[template_id]
      },
      annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false }
    }.freeze

    def call
      template = Template.accessible_by(current_ability).find(mcp_params['template_id'])
      # Each change asks its own question below; this one satisfies check_authorization when nothing changes.
      authorize!(:read, template)
      shared, groups = mcp_params.values_at('shared', 'groups')

      return render_tool_error('Give shared, groups or both') if shared.nil? && groups.nil?
      return render_tool_error('shared must be true or false') unless shared.nil? || shared.in?([true, false])
      unless groups.nil? || (groups.is_a?(Array) && groups.all?(Integer))
        return render_tool_error('groups must be a list of group ids')
      end

      unless shared.nil?
        authorize!(:update, template)
        authorize!(:share, template)
      end

      added, removed = group_changes(template, groups) if groups

      Template.transaction do
        template.update!(stark_shared: shared) unless shared.nil?
        Array(removed).each(&:destroy!)
        Array(added).each(&:save!)
      end

      render_tool_result(id: template.id, name: template.name, shared: template.stark_shared,
                         groups: template.stark_groups.reload.order(:name).map { |g| { id: g.id, name: g.name } })
    end

    private

    def group_changes(template, ids)
      current = template.stark_group_shares.to_a
      # A group already shared may stay listed even if this person cannot see it; a new one must be visible.
      new_ids = ids.uniq - current.map(&:group_id)
      wanted = Stark::Groups::Group.accessible_by(current_ability)
                                   .where(account_id: current_user.account_id, id: new_ids).to_a
      raise ActiveRecord::RecordNotFound if wanted.size != new_ids.size

      added = wanted.map { |g| Stark::Groups::TemplateShare.new(template:, group: g) }
      removed = current.reject { |s| s.group_id.in?(ids) }

      added.each { |s| authorize!(:create, s) }
      removed.each { |s| authorize!(:destroy, s) }

      [added, removed]
    end
  end
end
