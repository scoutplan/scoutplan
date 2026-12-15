# rubocop:disable Metrics/ClassLength
class Event < ApplicationRecord
  include ThroughAssociations
  include Insertable
  include StaticMappable
  include DatePresentable
  include Replyable
  include Icalendarable
  include Onlineable
  include Remindable
  include Notifiable
  extend DateTimeAttributes

  date_time_attrs_for :starts_at, :ends_at

  attr_accessor :repeats, :repeats_until, :notify_members, :notify_recipients, :notify_message, :document_library_ids,
    :current_member, :event_organizer_unit_membership_ids

  default_scope { where(parent_event_id: nil).order(starts_at: :asc) }

  belongs_to :unit
  belongs_to :series_parent, class_name: "Event", optional: true
  belongs_to :parent_event, class_name: "Event", optional: true
  belongs_to :event_category

  has_many :documents, as: :documentable, dependent: :destroy
  has_many :document_types, as: :document_typeable, dependent: :destroy
  has_many :event_activities, dependent: :destroy
  has_many :event_locations, inverse_of: :event, dependent: :destroy
  has_many :event_organizers, dependent: :destroy
  has_many :event_rsvps, dependent: :destroy
  has_many :event_shifts, -> { chronological }, dependent: :destroy, inverse_of: :event
  has_many :locations, as: :locatable, dependent: :destroy
  has_many :locations, through: :event_locations
  has_many :noticed_events, as: :record, dependent: :destroy, class_name: "Noticed::Event"
  has_many :notifications, through: :noticed_events, class_name: "Noticed::Notification"
  has_many :payments, dependent: :destroy
  has_many :photos, dependent: :destroy
  has_many :members, through: :event_rsvps
  has_many :sub_events, class_name: "Event", foreign_key: "parent_event_id"
  has_many :unit_memberships, through: :event_rsvps
  has_many :organizer_members, through: :event_organizers, source: :unit_membership

  has_one :chat, as: :chattable, dependent: :destroy

  has_rich_text :description

  has_one_attached :static_map
  has_one_attached :cover_photo
  has_many_attached :attachments
  has_many_attached :private_attachments

  has_paper_trail versions: {scope: -> { order("id desc") }}

  has_secure_token

  # the form submits a row per location_type at a stable index, so unfilled
  # roles arrive as blanks; without this they would create empty rows
  accepts_nested_attributes_for :event_locations, allow_destroy: true,
    reject_if: ->(attrs) { attrs[:location_id].blank? && attrs[:id].blank? }
  # A new time slot row left completely blank on the form is ignored rather than failing validation.
  accepts_nested_attributes_for :event_shifts, allow_destroy: true,
                                               reject_if: ->(attrs) { attrs["id"].blank? && attrs["name"].blank? && attrs["starts_at"].blank? }
  # accepts_nested_attributes_for :event_organizers, allow_destroy: true

  accepts_through_attributes_for :event_organizers, joining: :unit_membership, key: :id

  alias_method :rsvps, :event_rsvps
  alias_method :category, :event_category
  alias_method :activities, :event_activities
  alias_method :organizers, :event_organizers
  alias_method :shifts, :event_shifts
  # alias_method :attendees, :unit_memberships

  validates_presence_of :title, :starts_at, :ends_at
  validate :dates_are_subsequent
  ATTACHMENT_CONTENT_TYPES = [
    "image/png", "image/jpeg", "image/gif", "application/pdf", "text/plain",
    "application/msword",
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
    "application/vnd.ms-excel",
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    "application/vnd.ms-powerpoint",
    "application/vnd.openxmlformats-officedocument.presentationml.presentation"
  ].freeze

  ATTACHMENT_MAX_SIZE = {less_than: 10.megabytes, message: "must be less than 10 MB"}.freeze

  # both sets are uploaded through the same control and differ only in who can
  # see them, so they get the same content type and size rules
  validates :attachments,
    content_type: ATTACHMENT_CONTENT_TYPES,
    size: ATTACHMENT_MAX_SIZE

  validates :private_attachments,
    content_type: ATTACHMENT_CONTENT_TYPES,
    size: ATTACHMENT_MAX_SIZE

  enum :status, {draft: 0, published: 1, cancelled: 2, archived: 3}

  # what members who can't see drafts get on the calendar: cancelled events stay listed (with a
  # cancelled badge) so people learn the event is off rather than seeing it silently vanish
  scope :listed, -> { where(status: %i[published cancelled]) }

  # TODO: clean up this mess
  scope :past, -> { where("starts_at < ?", Date.current.in_time_zone) }
  scope :future, -> { where("ends_at > ?", Date.current.in_time_zone) }
  scope :recent, -> { where("starts_at BETWEEN ? AND ?", 4.weeks.ago, Date.current) }
  scope :this_week, lambda {
    where("starts_at BETWEEN ? AND ?", Time.current, 6.days.from_now.at_end_of_day.in_time_zone)
  }
  scope :upcoming, -> { where("starts_at BETWEEN ? AND ?", Time.current, 35.days.from_now) }
  scope :coming_up, -> { where("starts_at BETWEEN ? AND ?", 7.days.from_now, 35.days.from_now) }
  scope :further_out, -> { where("starts_at > ?", 35.days.from_now) }
  scope :rsvp_required, -> { where(requires_rsvp: true) }
  scope :today, lambda {
    where("starts_at BETWEEN ? AND ?", Time.zone.now.beginning_of_day, Time.zone.now.at_end_of_day)
  }
  scope :imminent, lambda {
    where("starts_at BETWEEN ? AND ?",
      (Time.zone.now.hour < 12) ? Time.zone.now.middle_of_day : Time.zone.now.end_of_day,
      (Time.zone.now.hour < 12) ? Time.zone.now.end_of_day : Time.zone.now.end_of_day + 12.hours)
  }

  scope :recent_and_future, -> { where("starts_at > ?", 4.weeks.ago) }
  scope :recent_and_upcoming, -> { where("starts_at BETWEEN ? AND ?", 4.weeks.ago, 35.days.from_now) }
  scope :this_season, -> { where("starts_at BETWEEN ? AND ?", this_season_starts_at, this_season_ends_at) }
  scope :next_season, -> { where("starts_at BETWEEN ? AND ?", next_season_starts_at, next_season_ends_at) }
  scope :intending_to_go, -> { where("response IN ['accepted', 'accepted_pending']") }
  scope :rsvp_expiring_soon, -> { where("rsvp_closes_at BETWEEN ? AND ?", Time.current, Date.tomorrow.at_end_of_day) }

  acts_as_taggable_on :tags
  acts_as_taggable_tenant :unit_id

  delegate :next_season_starts_at, :next_season_ends_at, to: :unit

  auto_strip_attributes :website

  after_save_commit :save_event_organizers
  after_create :create_series

  def create_series
    return unless repeats == "yes" && repeats_until.present?
    return if series_parent_id.present? # don't recurse

    EventSeries.create_with(self, repeats_until: repeats_until)
  end

  def initialize_copy(original)
    original.event_locations.each do |loc|
      event_locations << loc.dup
    end
  end

  def save_event_organizers
    return unless event_organizer_unit_membership_ids.present?

    event_organizers.where("unit_membership_id NOT IN (?)", event_organizer_unit_membership_ids).destroy_all
    event_organizer_unit_membership_ids.map do |value|
      event_organizers.create_with(assigned_by: current_member).find_or_create_by(unit_membership_id: value)
    end
  end

  def category_name
    event_category.name
  end

  # validations
  def this_season_starts_at
    unit.this_season_starts_at
  end

  def dates_are_subsequent
    errors.add(:ends_at, "must be after start_date") if starts_at > ends_at
  end

  # convenience methods
  def full_title
    "#{unit.name} #{title}"
  end

  def organizable?
    requires_rsvp
  end

  def started?
    starts_at.past?
  end

  def ended?
    ends_at.past?
  end

  def past?
    ended?
  end

  # cost_adult is nullable, so coerce rather than risk a TypeError on nil
  def requires_payment?
    (cost_adult.to_i + cost_youth.to_i).positive?
  end

  # The app renders a single "per person" price wherever these match, so the
  # difference is derived rather than stored.
  def costs_differ?
    cost_adult.to_i != cost_youth.to_i
  end

  def requirements?
    requires_rsvp? || requires_payment? || documents_required?
  end

  ### RSVP-related methods
  def headcount_limit_reached?
    return false unless limits_headcount?

    rsvps.accepted.count >= max_total_attendees
  end

  def headcount_remaining
    return 0 unless limits_headcount?

    max_total_attendees - rsvps.accepted.count
  end

  # override getter
  def rsvp_closes_at
    read_attribute(:rsvp_closes_at)&.at_end_of_day || starts_at
  end

  # draft is deliberately not a factor: whether RSVPs are open is a question
  # about the RSVP window and capacity, not about publication state. Who can
  # *see* a draft event is a separate question, answered by EventPolicy#show?.
  def rsvp_open?
    !cancelled? &&
      requires_rsvp? &&
      rsvp_closes_at.future? &&
      !headcount_limit_reached? &&
      (rsvp_opens_at.nil? || rsvp_opens_at.past?)
  end

  def requires_rsvp?
    requires_rsvp
  end

  def rsvp_closed?
    !rsvp_open?
  end

  def rsvps?
    rsvps.accepted.count.positive?
  end

  def shifts?
    event_shifts.count.positive?
  end

  ### temporal state

  def today?
    starts_at.today? && published?
  end

  def in_progress?
    published? && starts_at.past? && ends_at.future?
  end

  def chat
    super || Chat.find_or_create_by(chattable: self)
  end

  def chat?
    requires_rsvp
  end

  def cancellable?(member)
    published? && EventPolicy.new(member, self).cancel?
  end

  def deleteable?(member)
    persisted? && (cancelled? || draft?) && EventPolicy.new(member, self).delete?
  end

  def series?
    !new_record? && series_parent_id.present?
  end

  def rsvp_for(member)
    event_rsvps.find_by(unit_membership_id: member.id)
  end

  def series
    unit.events.where(series_parent_id: series_parent_id)
  end

  def title_and_date
    "#{title} on #{starts_at.strftime("%b %d")}"
  end

  def destination
    address || location
  end

  def documents_required?
    document_types.present?
  end

  def non_respondents
    unit.unit_memberships.includes([:user]).order("users.last_name, users.first_name").status_active - unit_memberships
  end

  def non_invitees
    unit.unit_memberships.joins(:user).status_registered.order("users.last_name, users.first_name") - unit_memberships
  end

  def primary_location
    event_locations.select { |el| %w[arrival activity].include?(el.location_type) }.first&.location
  end

  def limits_headcount?
    max_total_attendees&.positive?
  end

  # the value's presence is the toggle state, as with limits_headcount?
  def requires_adult_headcount?
    min_headcount_adult&.positive?
  end

  def requires_youth_headcount?
    min_headcount_youth&.positive?
  end

  def location
    primary_location&.name
  end

  def address
    primary_location&.address
  end

  def map_address
    primary_location&.map_address
  end

  def mappable?
    primary_location&.mappable?
  end

  def find_location(location_type)
    event_locations.find_by(location_type: location_type)&.location
  end

  def full_address(location_type = nil)
    return primary_location&.full_address || "TBD" unless location_type.present?

    find_location(location_type)&.full_address
  end

  def initialize_chat
    Chat.find_or_create_by(chattable: self)
    chat
  end

  def mapping_address(location_type = nil)
    location = find_location(location_type || "arrival")
    location&.map_name || location&.address
  end

  def series_scope(unit_membership = nil)
    if unit_membership && EventPolicy.new(unit_membership).view_drafts?
      unit.events.all
    else
      unit.events.published
    end
  end

  def next(unit_membership = nil)
    @next = series_scope(unit_membership).where("starts_at > ?", starts_at).order("starts_at ASC").first
  end

  def previous(unit_membership = nil)
    @previous = series_scope(unit_membership).where("starts_at < ?", starts_at).order("starts_at ASC").last
  end

  def packing_lists
    unit.packing_lists.where("id IN (?)", packing_list_ids.reject(&:zero?).uniq)
  end

  def packing_list_items
    packing_lists.map(&:packing_list_items).flatten.uniq
  end

  # @interface Chattable
  def chat_recipients
    result = rsvps.accepted.select { |r| r.member.smsable? }.collect(&:member)
    result.flatten.uniq
  end

  def chat_topic
    "#{title} (scheduled for #{starts_at.strftime("%b %d")})"
  end

  def organizer?(member)
    organizers.map(&:unit_membership).include?(member)
  end

  def organizers?
    organizers.any?
  end

  def reply_to
    return organizers.map(&:email_address_with_name).join(", ") if organizers?

    unit.members.admin.map(&:email_address_with_name).join(", ")
  end

  # implemented for Sendable to compute message recipients
  def audience
    "event_#{id}_attendees"
  end

  def notification_recipients
    recipients = requires_rsvp ? rsvps.accepted.collect(&:member) : unit.members.status_active
    recipients = recipients.tagged_with(tags.pluck(:name)) if tags.any?

    with_guardians(recipients)
  end

  def adult_headcount_met?
    return true unless min_headcount_adult

    event_rsvps.accepted.adult.count >= min_headcount_adult
  end

  def youth_headcount_met?
    return true unless min_headcount_youth

    event_rsvps.accepted.youth.count >= min_headcount_youth
  end

  # Time slots that have a minimum headcount they haven't reached yet.
  def understaffed_shifts
    event_shifts.select { |shift| shift.requires_headcount? && !shift.headcount_met? }
  end

  def headcount_met?
    adult_headcount_met? && youth_headcount_met?
  end

  def attendees
    UnitMembership.where(id: event_rsvps.accepted.pluck(:unit_membership_id))
  end

  def recipients
    # event_rsvps.accepted.includes(:unit_membership).map(&:unit_membership).uniq
    MessageRecipient.with_guardians(attendees)
  end

  # is this event "contactable," meaning it has an audience that can be notified?
  def contactable?
    requires_rsvp? && recipients.any?
  end

  # Diagnostic payload for tracking down "off by a day" reports.
  # See EventsController#create/#update/#show for emission points.
  def timezone_snapshot(context:)
    unit_tz = unit&.time_zone
    {
      context: context,
      event_id: id,
      unit_id: unit_id,
      unit_time_zone: unit_tz,
      all_day: all_day,
      starts_at_utc: starts_at&.utc&.iso8601,
      ends_at_utc: ends_at&.utc&.iso8601,
      starts_at_in_unit_tz: unit_tz ? starts_at&.in_time_zone(unit_tz)&.iso8601 : nil,
      ends_at_in_unit_tz: unit_tz ? ends_at&.in_time_zone(unit_tz)&.iso8601 : nil,
      rails_time_zone: Time.zone&.name,
      system_today: Date.today.iso8601,
      rails_today: Date.current.iso8601,
      now_in_unit_tz: unit_tz ? Time.current.in_time_zone(unit_tz).iso8601 : nil
    }
  end

  def report_timezone_snapshot(context:)
    Honeybadger.event("event_timezone_snapshot", timezone_snapshot(context: context))
  rescue => e
    Rails.logger.warn("event_timezone_snapshot report failed: #{e.message}")
  end
end
# rubocop:enable Metrics/ClassLength
