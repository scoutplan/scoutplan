class SettingsController < UnitContextController
  def edit
    @page_title = [current_unit.name, "Settings"]
    authorize current_unit, policy_class: UnitSettingsPolicy
  end

  def index
    authorize current_unit, :edit?
  end

  def automated_messages
    authorize current_unit, :edit?
  end

  def documents
    authorize current_unit, :edit?
  end

  def test_communications; end

  # Renders the next Weekly Digest in the browser, as the signed-in admin would receive it.
  # GET shows the saved note; POST (from the note editor) shows the unsaved draft, marked DRAFT.
  # Nothing is sent.
  def digest_preview
    authorize current_unit, :edit?
    draft = digest_note_draft_param
    mail = WeeklyDigestMailer.with(unit: current_unit, recipient: current_member,
                                   digest_note_html: current_unit.digest_note_preview_html(draft),
                                   digest_note_draft: !draft.nil?)
                             .weekly_digest_notification
    html = (mail.html_part || mail).body.decoded
    render html: html.html_safe, layout: false
  end

  # Modal with the rich-text editor for the digest note.
  def edit_digest_note
    authorize current_unit, :edit?
  end

  def update_digest_note
    authorize current_unit, :edit?
    current_unit.update!(digest_note: digest_note_draft_param.to_s)
    current_unit.settings(:communication).update!(digest_note_keep: params[:keep] == "1" ? "true" : "false")
    redirect_to unit_automated_messages_path(current_unit), notice: t("settings.notices.digest_note_saved")
  end

  private

  def digest_note_draft_param
    params.dig(:unit, :digest_note)
  end
end
