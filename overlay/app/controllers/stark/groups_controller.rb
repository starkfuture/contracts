# frozen_string_literal: true

module Stark
  # The groups page (Settings -> Groups): everyone sees their groups; admins create and delete groups and set
  # their address; a group's managers add and remove members. The same rules as the MCP group tools.
  class GroupsController < ApplicationController
    before_action :load_group, except: %i[index create]

    def index
      authorize!(:read, Groups::Group)

      @groups = Groups::Group.accessible_by(current_ability).where(account_id: current_account.id)
                             .preload(:templates, memberships: :user).order(:name)
      @new_group = Groups::Group.new(account_id: current_account.id)
    end

    def create
      group = Groups::Group.new(account_id: current_account.id, name: params[:name], email: params[:email])
      authorize!(:create, group)

      done(group.save, group, 'Group created')
    end

    def update
      authorize!(:update, @group)

      done(@group.update(email: params[:email]), @group, 'Address saved')
    end

    def destroy
      authorize!(:destroy, @group)

      @group.destroy!
      redirect_to stark_groups_path, notice: 'Group deleted'
    end

    def add_member
      role = params[:role].presence || Groups::MEMBER
      user = User.where(account_id: @group.account_id).active.where.not(role: 'integration')
                 .find_by(email: params[:email].to_s.strip.downcase)
      return redirect_to(stark_groups_path, alert: 'No active DocuSeal user has that email') unless user

      membership = @group.memberships.find_or_initialize_by(user:)
      authorize!(:update, membership) if membership.persisted? && membership.role != role
      membership.role = role
      authorize!(:create, membership) if membership.new_record?

      done(membership.save, membership, 'Member saved')
    end

    def remove_member
      membership = @group.memberships.find_by!(user_id: params[:user_id])
      authorize!(:destroy, membership)

      membership.destroy!
      redirect_to stark_groups_path, notice: 'Member removed'
    end

    private

    def load_group
      @group = Groups::Group.accessible_by(current_ability).find(params[:id])
      # Every action asks its own question below; this one satisfies check_authorization on the paths
      # that stop early (unknown email, nothing to change).
      authorize!(:read, @group)
    end

    def done(saved, record, notice)
      if saved
        redirect_to stark_groups_path, notice:
      else
        redirect_to stark_groups_path, alert: record.errors.full_messages.join(', ')
      end
    end
  end
end
