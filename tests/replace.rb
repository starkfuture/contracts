# frozen_string_literal: true

# The MCP replace_template_document tool on real files, through the real /mcp endpoint (an integration
# session in the pod, each user with their own MCP token). Only the download is stood in for: URLs on
# pdf.stark-test.example answer with PDFs made here, after upstream's own URL check. Run after seed.rb:
#     bin/rails runner /tmp/replace.rb      prints PASS/FAIL lines and REPLACE=<failed>
require 'securerandom'

def pdf(pages, signature: nil)
  doc = HexaPDF::Document.new
  pages.times do |i|
    canvas = doc.pages.add.canvas
    canvas.font('Helvetica', size: 12).text("Supply agreement, page #{i + 1}", at: [50, 700])
    next unless signature && i == pages - 1

    canvas.font('Helvetica', size: 20).text(signature, at: [100, 140])
    canvas.line(90, 130, 300, 130).stroke
  end
  io = StringIO.new
  doc.write(io)
  io.string
end

two = Zip::OutputStream.write_buffer do |zip|
  %w[a.pdf b.pdf].each do |name|
    zip.put_next_entry(name)
    zip.write(pdf(2))
  end
end
FILES = { 'signed.pdf' => pdf(2, signature: 'Jane Signer'), 'clean.pdf' => pdf(2), 'one.pdf' => pdf(1),
          'annex.pdf' => pdf(1), 'two.zip' => two.string, 'broken.pdf' => pdf(2)[0, 200] }.freeze
DownloadUtils.singleton_class.prepend(Module.new do
  def call(url, validate: false)
    uri = URI(url)
    return super unless uri.host == 'pdf.stark-test.example'

    validate_uri!(uri) if validate
    Struct.new(:body).new(FILES.fetch(uri.path.delete_prefix('/')))
  end
end)

$failed = 0
def check(name, ok, detail = nil)
  $failed += 1 unless ok
  puts "#{ok ? 'PASS' : 'FAIL'} replace: #{name}#{"  [#{detail}]" if detail && !ok}"
end

account = Account.order(:id).first
users = %w[admin tm m1].to_h { |k| [k, account.users.find_by!(email: "#{k}@stark-test.example")] }
tokens = users.transform_values { |u| u.mcp_tokens.create!(name: 'replace').token }

def template_for(account, author, shared: false)
  uuid = SecureRandom.uuid
  t = account.templates.create!(author:, folder: TemplateFolders.find_or_create_by_name(author, 'Default'),
                                name: "Replace #{SecureRandom.hex(3)}", stark_shared: shared,
                                submitters: [{ 'name' => 'Signer', 'uuid' => uuid }], fields: [], schema: [])
  docs = %w[signed.pdf annex.pdf].map do |f|
    file = Tempfile.new(['doc', '.pdf'], binmode: true)
    file.write(FILES[f])
    file.rewind
    upload = ActionDispatch::Http::UploadedFile.new(tempfile: file, filename: f, type: 'application/pdf')
    Templates::CreateAttachments.call(t, { files: [upload] }).first.first
  end
  area = ->(doc, page, y) { { 'uuid' => SecureRandom.uuid, 'attachment_uuid' => doc.uuid, 'page' => page, 'x' => 0.1, 'y' => y, 'w' => 0.3, 'h' => 0.05 } }
  fields = [['Name', [area.call(docs[0], 0, 0.2)]], ['Signature', [area.call(docs[0], 1, 0.8), area.call(docs[1], 0, 0.5)]]]
  t.update!(schema: [{ 'attachment_uuid' => docs[0].uuid, 'name' => 'Supply Agreement' },
                     { 'attachment_uuid' => docs[1].uuid, 'name' => 'Annex' }],
            fields: fields.map { |n, a| { 'uuid' => SecureRandom.uuid, 'submitter_uuid' => uuid, 'name' => n, 'type' => 'text', 'areas' => a } })
  t
end

session = ActionDispatch::Integration::Session.new(Rails.application)
session.host = 'localhost'
# Each request on its own thread: the app's executor resets the per-thread state the runner relies on.
call = lambda do |who, args|
  Thread.new do
    session.post '/mcp', params: { jsonrpc: '2.0', id: 1, method: 'tools/call',
                                   params: { name: 'replace_template_document', arguments: args } }.to_json,
                         headers: { 'Authorization' => "Bearer #{tokens[who]}", 'Content-Type' => 'application/json' }
    res = JSON.parse(session.response.body)['result'] || {}
    text = res.dig('content', 0, 'text').to_s
    [session.response.status, res['isError'] ? text : JSON.parse(text)]
  end.value
end
url = ->(f) { "https://pdf.stark-test.example/#{f}" }

# Who may: whoever may edit the template (TemplateDocumentsController#create asks :update).
private_tm = template_for(account, users['tm'])
shared_tm = template_for(account, users['tm'], shared: true)
own_m1 = template_for(account, users['m1'])
private_admin = template_for(account, users['admin'])
s, out = call.call('m1', template_id: private_tm.id, url: url.call('clean.pdf'))
check('member on a private template of someone else -> Not found', s == 200 && out == 'Not found', "#{s} #{out}")
shared_before = [shared_tm.schema, shared_tm.fields, shared_tm.documents.count]
s, out = call.call('m1', template_id: shared_tm.id, url: url.call('clean.pdf'))
check('member on a shared template it did not write -> Forbidden over HTTP 200',
      s == 200 && out == 'Forbidden: your DocuSeal role does not allow this.', "#{s} #{out}")
check('a refused call changed nothing and kept no file',
      [shared_tm.reload.schema, shared_tm.fields, shared_tm.documents.count] == shared_before)
[['m1', own_m1, 'member on its own template'], ['tm', private_admin, "template manager on an admin's private template"],
 ['tm', shared_tm, 'template manager on a shared template'], ['admin', own_m1, "admin on a member's template"]].each do |who, t, label|
  s, out = call.call(who, template_id: t.id, url: url.call('clean.pdf'))
  check("#{label} -> replaced", s == 200 && out.is_a?(Hash) && out['id'] == t.id, "#{s} #{out}")
end

# A real replace: the signed PDF swapped for the clean one, every field where it was, the name kept.
t = template_for(account, users['tm'])
before = t.reload.fields.deep_dup
old_uuid = t.schema[0]['attachment_uuid']
annex_uuid = t.schema[1]['attachment_uuid']
s, out = call.call('tm', template_id: t.id, url: "#{url.call('clean.pdf')}?X-Amz-Signature=abc") # a signed link
t.reload
new_doc = t.documents.find_by(uuid: t.schema[0]['attachment_uuid'])
check('answers id, kept name, page count and an admin-host edit_url',
      s == 200 && out == { 'id' => t.id, 'document_name' => 'Supply Agreement', 'pages' => 2,
                           'edit_url' => "#{ENV.fetch('STARK_ADMIN_URL')}/templates/#{t.id}/edit" }, "#{s} #{out}")
check('the document points at a new attachment holding exactly the new file',
      new_doc && new_doc.uuid != old_uuid && new_doc.blob.download == FILES['clean.pdf'] &&
      FILES['signed.pdf'] != FILES['clean.pdf'], new_doc&.uuid)
check('the schema name is kept (not the uploaded file name)', t.schema[0]['name'] == 'Supply Agreement', t.schema[0])
moved = before.map { |f| f.merge('areas' => f['areas'].map { |a| a['attachment_uuid'] == old_uuid ? a.merge('attachment_uuid' => new_doc&.uuid) : a }) }
check('same fields, every area in place, now on the new attachment', t.fields == moved && t.fields.size == 2, t.fields)
check('the other document and its area are untouched',
      t.schema[1] == { 'attachment_uuid' => annex_uuid, 'name' => 'Annex' } &&
      t.fields[1]['areas'][1]['attachment_uuid'] == annex_uuid, t.schema[1])
check('the old file stays attached (contracts already made from it), as upstream',
      t.documents.exists?(uuid: old_uuid))

# document_index and document_name.
s, out = call.call('tm', template_id: t.id, url: url.call('one.pdf'), document_index: 1, document_name: 'Annex v2')
check('document_index 1 with document_name renames only that document',
      s == 200 && out['document_name'] == 'Annex v2' && t.reload.schema.pluck('name') == ['Supply Agreement', 'Annex v2'] &&
      t.fields[1]['areas'][1]['attachment_uuid'] == t.schema[1]['attachment_uuid'], "#{out} #{t.schema}")

# Refusals that must leave the template exactly as it was.
snapshot = [t.reload.schema, t.fields, t.documents.count]
s, out = call.call('tm', template_id: t.id, url: url.call('one.pdf'))
check('a different page count is refused as Forbidden, nothing changed, the new file not kept',
      s == 200 && out.to_s.start_with?('Forbidden: the new file has 1 pages and the document has 2') &&
      [t.reload.schema, t.fields, t.documents.count] == snapshot, "#{out} #{t.documents.count} vs #{snapshot[2]}")
s, out = call.call('tm', template_id: t.id, url: url.call('two.zip'))
check('a ZIP of two documents is refused and neither is kept',
      s == 200 && out == 'The file must be one document (PDF, DOCX or image), not a ZIP.' && t.reload.documents.count == snapshot[2], "#{out} #{t.documents.count}")
s, out = call.call('tm', template_id: t.id, url: url.call('clean.pdf'), document_index: 2)
check('a document_index out of range is an error', out == 'document_index must be 0..1', out)
s, out = call.call('tm', template_id: t.id, url: 'http://pdf.stark-test.example/clean.pdf')
check('a plain-http url is refused by the upstream download check', out.to_s.include?('Only HTTPS is allowed'), out)
s, out = call.call('tm', template_id: t.id, url: url.call('broken.pdf'))
check('a truncated PDF is a tool error and nothing is kept',
      s == 200 && out == 'The file is not a readable PDF.' && t.reload.documents.count == snapshot[2], "#{s} #{out}")
s, out = call.call('tm', template_id: t.id, url: 'https://unreachable.invalid/clean.pdf')
check('an unreachable host is a tool error, not an HTTP 500', s == 200 && out.to_s.start_with?('Error loading'), "#{s} #{out}")
s, out = call.call('tm', template_id: t.id, url: 'https://example.com:abc/clean.pdf')
check('a malformed URL is a tool error, not an HTTP 500', s == 200 && out.to_s.start_with?('Error loading'), "#{s} #{out}")
check('none of the refusals changed the template', [t.reload.schema, t.fields, t.documents.count] == snapshot)

puts "REPLACE=#{$failed}"
