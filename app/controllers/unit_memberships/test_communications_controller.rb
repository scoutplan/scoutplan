# frozen_string_literal: true

class UnitMemberships::TestCommunicationsController < UnitContextController
  def index
    @target_member = UnitMembership.find(params[:member_id])
    authorize @target_member
  end

  def create
    @target_member = UnitMembership.find(params[:member_id])
    authorize @target_member
    return head(:unprocessable_entity) unless params[:message_type] == "digest"

    draft = params.dig(:unit, :digest_note)
    send_digest(draft)
    notice = t("settings.notices.digest_test_sent", email: @target_member.email)
    return redirect_back(fallback_location: unit_member_test_communications_path(current_unit, @target_member),
                         notice: notice) if draft.nil?

    # Sent from the note editor: confirm inside the modal so the unsaved draft isn't lost.
    render turbo_stream: turbo_stream.update("digest_note_status", notice)
  end

  private

  # +draft+ is the note editor's unsaved contents, or nil to use the saved note.
  def send_digest(draft = nil)
    unit = @target_member.unit
    WeeklyDigestNotifier.with(unit: unit, digest_note_html: unit.digest_note_preview_html(draft),
                              digest_note_draft: !draft.nil?).deliver(@target_member)
  end
end
