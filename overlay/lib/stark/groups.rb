# frozen_string_literal: true

module Stark
  # Groups give a team shared access to the contracts of the templates shared with it (rules in
  # Stark::Ability). Admins create and delete groups and set their address; a group's managers add and
  # remove its members. Access is computed on every request from the current memberships and shares, so
  # removing a person or unsharing a template takes effect at once.
  module Groups
    MEMBER = 'member'
    MANAGER = 'manager'
    ROLES = [MEMBER, MANAGER].freeze

    class Group < ApplicationRecord
      self.table_name = 'stark_groups'
      belongs_to :account
      has_many :memberships, class_name: 'Stark::Groups::Membership', inverse_of: :group
      has_many :template_shares, class_name: 'Stark::Groups::TemplateShare', inverse_of: :group
      has_many :templates, through: :template_shares

      normalizes :name, with: ->(v) { v.to_s.squish }
      normalizes :email, with: ->(v) { v.to_s.strip.downcase.presence }
      validates :name, presence: true, uniqueness: { scope: :account_id, case_sensitive: false }
      # One plain address: DocuSeal would mail every address in a list.
      validates :email, format: { with: /\A[^@\s,;<>]+@[^@\s,;<>]+\z/ }, allow_nil: true
    end

    class Membership < ApplicationRecord
      self.table_name = 'stark_group_memberships'
      belongs_to :group, class_name: 'Stark::Groups::Group'
      belongs_to :user
      validates :role, inclusion: { in: ROLES }
      validate { errors.add(:user, 'is not in this account') if user && group && user.account_id != group.account_id }
    end

    class TemplateShare < ApplicationRecord
      self.table_name = 'stark_template_group_shares'
      belongs_to :group, class_name: 'Stark::Groups::Group'
      belongs_to :template
      validate { errors.add(:template, 'is not in this account') if template && group && template.account_id != group.account_id }
    end

    # Template associations the rules read: template -> shares -> groups -> memberships.
    module TemplateAssociations
      extend ActiveSupport::Concern

      included do
        has_many :stark_group_shares, class_name: 'Stark::Groups::TemplateShare', inverse_of: :template
        has_many :stark_groups, through: :stark_group_shares, source: :group
        has_many :stark_group_memberships, through: :stark_groups, source: :memberships
      end
    end

    module_function

    # Addresses of the groups the contract's template is shared with now: each gets a copy of the
    # signed contract, like a template's BCC (patches/0019).
    def copy_addresses(submission)
      return [] unless submission.template_id

      Group.joins(:template_shares).where(stark_template_group_shares: { template_id: submission.template_id })
           .where.not(email: nil).pluck(:email).map(&:downcase).uniq
    end
  end
end
