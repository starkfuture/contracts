# frozen_string_literal: true

module Stark
  # Links meant for staff open the internal admin host (STARK_ADMIN_URL). APP_URL is the public signer
  # host, where admin pages do not open. Unset: upstream's links, on APP_URL. See FORK.md.
  module AdminLinks
    def self.url_options
      value = ENV['STARK_ADMIN_URL'].presence or return
      url = Addressable::URI.parse(value)
      { host: url.host, port: url.port, protocol: url.scheme } if url.host.present? # no scheme: upstream's
    end

    # Prepended to mailers and controllers whose every link is for staff.
    def default_url_options
      AdminLinks.url_options || super
    end

    # SubmitterMailer writes to signers, except these two emails to the sender.
    module SenderEmails
      ACTIONS = %w[completed_email declined_email].freeze

      def default_url_options
        (ACTIONS.include?(action_name) && AdminLinks.url_options) || super
      end
    end
  end
end
