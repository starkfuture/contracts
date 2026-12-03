# frozen_string_literal: true

# Stark permissions for every role except admin (admins keep DocuSeal's own rules: everything in
# the account). Called from the first line of Ability#initialize (patches/0001).
#
# Intent:
# - member: sees and sends only their own contracts; sees their own templates and the templates
#   shared within the company; edits only their own templates; no settings.
# - template_manager: as member for contracts; sees, creates, edits and shares every template.
# - Templates are private until a template_manager or admin shares them (Template#stark_shared).
# - Seeing a template never grants seeing other people's contracts made from it, except through a group:
#   a template shared with a group lets every member of the group send it and see every contract made
#   from it (anyone's), download it and resend a signer's invitation; its managers may also archive them.
#   Archiving is all they get: deleting a contract stays with its sender and admins (SubmissionGuard).
#
# Every rule is a hash condition, so CanCan's accessible_by turns it into SQL for every list,
# search, export, API index and MCP tool. Never add a block-only rule: it would be skipped there.
module Stark
  module Ability
    module_function

    def call(ability, user)
      account_id = user.account_id

      templates(ability, user, account_id)
      groups(ability, user, account_id)

      # Contracts: only the ones this person sent. `create` is checked on a blank Submission,
      # before its creator is set, so it is granted for new records (id: nil); reading the template
      # it is made from is checked separately by the controllers.
      ability.can %i[read update destroy], Submission, account_id: account_id, created_by_user_id: user.id
      ability.can :create, Submission, account_id: account_id, id: nil
      ability.can :manage, Submitter, account_id: account_id, submission: { created_by_user_id: user.id }

      # Contracts of templates shared with one of this person's groups. `resend` is the only signer action
      # a group member gets: `update` would let them change a signer's email or values.
      ability.can :read, Submission, account_id: account_id, template: in_group(user)
      ability.can :destroy, Submission, account_id: account_id, template: in_group(user, Stark::Groups::MANAGER)
      ability.can %i[read resend], Submitter, account_id: account_id, submission: { template: in_group(user) }

      # Their own profile, preferences, API key and MCP tokens. Upstream UsersController#update drops
      # `role` when people edit themselves, so managing their own user cannot make them admin.
      ability.can :manage, User, id: user.id, account_id: account_id
      ability.can :manage, UserConfig, user_id: user.id
      ability.can :manage, EncryptedUserConfig, user_id: user.id
      ability.can :manage, AccessToken, user_id: user.id
      ability.can :manage, McpToken, user_id: user.id
      ability.can :manage, :mcp
      # Managing their own user covers the profile page; the list of users is admin-only.
      ability.cannot :index, User
      # No AccountConfig, EncryptedConfig, WebhookUrl, Account or TemplateSharing rights: every
      # account setting (email texts, notifications, SMTP, storage, webhooks, users) is admin-only.
    end

    def templates(ability, user, account_id)
      if user.role == User::TEMPLATE_MANAGER_ROLE
        ability.can :manage, Template, account_id: account_id
        ability.can :manage, TemplateFolder, account_id: account_id
        return
      end

      # Values are lists on purpose: CanCan pre-fills a NEW record with every scalar value found in
      # the conditions of :create rules (Ability#attributes_for), so `stark_shared: true` would make
      # every template a member creates start out shared. Lists match the same rows and are skipped.
      readable = [{ author_id: [user.id] }, { stark_shared: [true] }]
      readable.each { |c| ability.can :read, Template, c.merge(account_id: account_id) }
      # `create` is checked twice: on a new template (its author is set after the check), and on the
      # SOURCE template when cloning (TemplatesClone*, Api::TemplatesClone). So: any new record, or a
      # clone of a template this person may read. Never "create per account": that clones anything.
      ability.can :create, Template, account_id: account_id, id: nil
      readable.each { |c| ability.can :create, Template, c.merge(account_id: account_id) }
      ability.can %i[update destroy], Template, account_id: account_id, author_id: user.id
      # Templates shared with one of their groups: see, send and clone, as a company-shared one.
      ability.can %i[read create], Template, account_id: account_id, **in_group(user)

      # Folder names are visible to everyone in the account (templates inside stay filtered).
      ability.can %i[read create], TemplateFolder, account_id: account_id
      ability.can %i[update destroy], TemplateFolder, account_id: account_id, author_id: user.id
    end

    # Groups (Stark::Groups). Everyone sees the groups they belong to; template managers see every group,
    # since they may share any template with any group. A group's managers add and remove its members
    # (not other managers), and share with it the templates they wrote.
    def groups(ability, user, account_id)
      g = Stark::Groups
      ability.can :read, g::Group, account_id: account_id, memberships: { user_id: [user.id] }
      managed = { account_id: account_id, memberships: { user_id: [user.id], role: [g::MANAGER] } }
      ability.can %i[create destroy], g::Membership, group: managed, role: [g::MEMBER]
      ability.can %i[create destroy], g::TemplateShare, group: managed, template: { author_id: [user.id] }
      return unless user.role == User::TEMPLATE_MANAGER_ROLE

      ability.can :read, g::Group, account_id: account_id
      ability.can %i[create destroy], g::TemplateShare, group: { account_id: account_id }
    end

    # Admins: every group, every member, every share (from lib/ability.rb, patches/0001).
    def admin(ability, user)
      g = Stark::Groups
      ability.can :manage, g::Group, account_id: user.account_id
      ability.can :manage, g::Membership, group: { account_id: user.account_id }
      ability.can :manage, g::TemplateShare, group: { account_id: user.account_id }
    end

    # Conditions on a Template: one of this person's groups (with that role, if given) has it shared.
    # Lists on purpose (see `templates`).
    def in_group(user, role = nil)
      { stark_group_memberships: { user_id: [user.id], **(role ? { role: [role] } : {}) } }
    end
  end
end
