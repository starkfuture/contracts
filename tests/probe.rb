# frozen_string_literal: true

# Read back what the API does not return: contracts' own BCC. tests/matrix.py sends one as a member
# and one as an admin; then, acting as a member, an unrelated save (as signing does) must keep the
# admin's BCC, and a BCC change must be put back. Prints JSON for tests/run_pod_tests.sh.
bccs = -> { Submission.all.map { |s| s.preferences['bcc_completed'].to_s } }
ours = Account.order(:id).first
admin_sub = Submission.all.find { |s| s.preferences['bcc_completed'] == 'archive-sub@stark-test.example' }
result = { member_bcc_kept: bccs.call.count { |b| b.include?('evil.example') },
           admin_bcc_kept: bccs.call.count { |b| b == 'archive-sub@stark-test.example' } }
if admin_sub
  Stark::Current.user = ours.users.find_by!(role: User::MEMBER_ROLE)
  admin_sub.update!(name: 'touched by a member')
  result[:admin_bcc_survives_member_save] =
    admin_sub.reload.preferences['bcc_completed'] == 'archive-sub@stark-test.example'
  admin_sub.preferences['bcc_completed'] = 'later@evil.example'
  admin_sub.save!
  result[:member_change_put_back] = admin_sub.reload.preferences['bcc_completed'] == 'archive-sub@stark-test.example'
  Stark::Current.reset
end

# Templates shared from a linked account (DocuSeal's testing-account feature, unused at Stark) bypass
# the Stark rules, so only admins may list them. Built in a transaction and rolled back.
ActiveRecord::Base.transaction do
  other = Account.create!(name: 'Linked probe', timezone: 'UTC', locale: 'en-US')
  author = other.users.create!(email: 'linked-probe@example.com', password: SecureRandom.hex(16),
                               first_name: 'L', last_name: 'P', role: User::ADMIN_ROLE)
  AccountLinkedAccount.create!(account: other, linked_account: ours)
  linked = Template.create!(account: other, author:, name: 'Linked probe template', fields: [], schema: [], submitters: [])
  TemplateSharing.create!(template: linked, account_id: ours.id, ability: 'read')
  %w[member template_manager admin].each do |role|
    result[:"linked_shared_#{role}"] = Templates.shared(ours.users.find_by!(role:)).count
  end
  raise ActiveRecord::Rollback
end
sub = Submission.joins(:submitters).first
html = SubmitterMailer.invitation_email(sub.submitters.first).message.body.decoded if sub # single-part HTML mail
result[:stark_email_layout] = html.to_s.include?('Stark Future')
result[:google_new_user_role] = User.find_by(email: 'newbie@stark-test.example')&.role
# The MCP invite_user tool sends upstream's invitation email (tests/matrix.py invites this address).
result[:mcp_invite_email] = EmailEvent.exists?(tag: 'user_invitation', email: 'invited@stark-test.example')

# Staff links open the admin host (STARK_ADMIN_URL, set on the test pod); signer links stay on APP_URL.
# Unset, every link is upstream's, on APP_URL. Everything rendered here is rolled back.
admin = ENV.fetch('STARK_ADMIN_URL').chomp('/')
app = Rails.application.routes.url_helpers.root_url(**Docuseal.default_url_options).chomp('/')
done = Submitter.where.not(completed_at: nil).first
page = ->(mail) { CGI.unescapeHTML((mail.html_part || mail).body.decoded) }
render_links = lambda do
  out = nil
  ActiveRecord::Base.transaction do
    staff = ours.users.find_by!(role: User::MEMBER_ROLE)
    SubmissionEvent.create!(submitter: done, event_type: :decline_form, data: { reason: 'probe' })
    mcp = Mcp::CreateTemplateController.new.send(:default_url_options)
    out = {
      invitation: page.call(UserMailer.invitation_email(staff).message),
      reset_password: page.call(Devise::Mailer.reset_password_instructions(staff, 'probe-token').message),
      completed_to_sender: page.call(SubmitterMailer.completed_email(done, staff).message),
      declined_to_sender: page.call(SubmitterMailer.declined_email(done, staff).message),
      submission_link_variable: ReplaceEmailVariables.call('{submission.link}', submitter: done),
      mcp_edit_url: Rails.application.routes.url_helpers.edit_template_url(1, **mcp),
      signer_invitation: page.call(SubmitterMailer.invitation_email(done).message),
      signer_copy: page.call(SubmitterMailer.documents_copy_email(done, sig: true).message),
      signer_documents_link_variable: ReplaceEmailVariables.call('{documents.link}', submitter: done)
    }
    raise ActiveRecord::Rollback
  end
  out
end
# staff: where staff links must point. Each must hold its links and none on the other host.
check_links = lambda do |out, staff|
  want = {
    invitation: ["#{staff}/invitation?reset_password_token=", "#{staff}/sign_in"],
    reset_password: ["#{staff}/password/edit?reset_password_token=probe-token"],
    completed_to_sender: ["#{staff}/submissions/#{done.submission_id}"],
    declined_to_sender: ["#{staff}/submissions/#{done.submission_id}"],
    submission_link_variable: ["#{staff}/submissions/#{done.submission_id}"],
    mcp_edit_url: ["#{staff}/templates/1/edit"],
    signer_invitation: ["#{app}/s/#{done.slug}"],
    signer_copy: ["#{app}/e/#{done.submission.slug}"],
    signer_documents_link_variable: ["#{app}/e/#{done.submission.slug}"]
  }
  want.to_h do |key, musts|
    other = staff == admin && !key.start_with?('signer') ? app : admin
    [key, musts.all? { |m| out[key].include?(m) } && !out[key].include?("#{other}/")]
  end
end
with_admin = render_links.call
result[:admin_links] = check_links.call(with_admin, admin)
result[:invitation_mentions_google] = with_admin[:invitation].include?('Sign in with Google')
ENV.delete('STARK_ADMIN_URL')
result[:admin_links_unset] = check_links.call(render_links.call, app)
ENV['STARK_ADMIN_URL'] = admin
# The group's address got the signed copy of the contract made from its template (tests/matrix.py
# "Groups"), though that contract was sent without emails.
result[:group_copy] = EmailEvent.exists?(email: 'it_support@stark-test.example')
# The server draws typed signatures in the font the signing page loads (same file, family name matching),
# and that font has the accented letters of European names.
name = Submitters::GenerateFontImage::FONT_ALIASES.fetch('signature')
font = Submitters::GenerateFontImage::FONTS.fetch(name)
family, charset = IO.popen(['fc-query', '-f', "%{family} %{style}\n%{charset}", font], &:read).split("\n", 2)
codes = charset.split.flat_map { |r| a, b = r.split('-').map(&:hex); (a..(b || a)).to_a }
letters = 'ÁÀÂÄÃÅÆÇÉÈÊËÍÎÏÑÓÒÔÖÕØŒÚÙÛÜÝŸßŁŻŹŚĆŃĄĘŠŽČŘĚŮĎŤŇŐŰĞİŞȘȚĐŪĀĒĪĶĻŅĢ'
result[:signature_font] = font == Rails.public_path.join('fonts/DancingScript-Regular.otf').to_s && family == name &&
                          ((letters + letters.downcase + 'ı').codepoints - codes - [0x307]).empty?
puts "PROBE=#{JSON.generate(result)}"
