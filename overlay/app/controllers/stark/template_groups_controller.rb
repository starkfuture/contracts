# frozen_string_literal: true

module Stark
  # Sets the groups a template is shared with, from the template page. Who may: template managers and admins
  # with any group, a group's managers with the templates they wrote (Stark::Ability). Every added and
  # removed group is authorized before anything is saved.
  class TemplateGroupsController < ApplicationController
    load_and_authorize_resource :template, id_param: :template_id

    def update
      ids = Array(params[:group_ids]).compact_blank.map(&:to_i).uniq
      current = @template.stark_group_shares.to_a
      # A group already shared may stay listed even if this person cannot see it; a new one must be visible.
      new_ids = ids - current.map(&:group_id)
      wanted = Groups::Group.accessible_by(current_ability).where(account_id: current_account.id, id: new_ids).to_a
      raise ActiveRecord::RecordNotFound if wanted.size != new_ids.size

      added = wanted.map { |g| Groups::TemplateShare.new(template: @template, group: g) }
      removed = current.reject { |s| s.group_id.in?(ids) }
      added.each { |s| authorize!(:create, s) }
      removed.each { |s| authorize!(:destroy, s) }

      Template.transaction do
        removed.each(&:destroy!)
        added.each(&:save!)
      end

      redirect_back fallback_location: template_path(@template), notice: 'Groups saved'
    end
  end
end
