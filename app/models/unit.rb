# rubocop:disable Metrics/ClassLength
class Unit < ApplicationRecord
  BUSINESS_HOURS = [9, 18].freeze
  include Seasons, DistributionLists

  has_one :payment_account

  has_many :documents, as: :documentable
  has_many :events
  has_many :event_categories
  has_many :external_integrations, dependent: :destroy
  has_many :unit_memberships
  has_many :users, through: :unit_memberships
  has_many :locations, through: :events
  has_many :news_items
  has_many :tasks, as: :taskable
  has_many :locations
  has_many :messages, through: :unit_memberships
  has_many :packing_lists, dependent: :destroy
  has_many :photos, dependent: :destroy
  has_many :payments, through: :events
  has_many :wiki_pages

  has_one_attached :logo

  # Optional admin-written note shown at the top of the next Weekly Digest. Cleared after the
  # digest sends unless settings(:communication).digest_note_keep is "true".
  has_rich_text :digest_note

  validates_presence_of :name
  validates_presence_of :location
  validates_presence_of :slug
  validates_uniqueness_of :email
  validates_uniqueness_of :slug

  alias_method :memberships, :unit_memberships
  alias_method :members, :unit_memberships
  alias_method :categories, :event_categories

  after_create :populate_categories
  before_validation :generate_slug

  enum :status, { active: "active", inactive: "inactive" }

  delegate :transaction_fees_covered_by, to: :payment_account

  has_settings class_name: "UnitSettings" do |s|
    s.key :appearance, defaults: { main_color: "#003F87" }
    s.key :communication, defaults: { config_timestamp: nil, digest: true, rsvp_nag: "true", event_reminders: true,
                                      digest_note_keep: "false",
                                      digest_day_of_week: SendWeeklyDigestJob::DEFAULT_DAY_OF_WEEK,
                                      digest_hour_of_day: SendWeeklyDigestJob::DEFAULT_HOUR_OF_DAY,
                                      rsvp_nag_day_of_week: RsvpNagJob::DEFAULT_DAY_OF_WEEK,
                                      rsvp_nag_hour_of_day: RsvpNagJob::DEFAULT_HOUR_OF_DAY }
    s.key :locale, defaults: { time_zone: "Eastern Time (US & Canada)",
                               meeting_location: nil, meeting_address: nil }
    s.key :utilities, defaults: { fire_scheduled_tasks: false }
    s.key :documents, defaults: { home_layout: "[]" }
    s.key :members, defaults: { tag_names: "[]" }
  end

  # Rendered HTML of the digest note, or nil when there isn't one. The digest job snapshots this
  # into the notifier params so every queued email renders the same note, even after it's cleared.
  def digest_note_html
    digest_note.present? ? digest_note.to_s : nil
  end

  # HTML for a preview or test send. With +draft+ (unsaved editor contents, possibly blank) it
  # renders that instead of the saved note, sanitized the same way Action Text renders it.
  def digest_note_preview_html(draft = nil)
    return digest_note_html if draft.nil?

    note = ActionText::RichText.new(body: draft)
    note.present? ? note.to_s : nil
  end

  def keep_digest_note?
    settings(:communication).digest_note_keep.to_s == "true"
  end

  # Clears the note only if it hasn't been edited since +sent_version+ (its updated_at at send
  # time), so an admin's edit made while the digest was going out isn't thrown away.
  def clear_digest_note!(sent_version:)
    note = reload_rich_text_digest_note
    return if note.nil? || note.updated_at != sent_version

    note.destroy!
    reload_rich_text_digest_note
  end

  def attachments
    ActiveStorage::Attachment.includes(:blob)
                             .with_all_variant_records
                             .where(record_type: "Event", record_id: events.collect(&:id))
  end

  def self.current
    @@current_unit
  end

  def self.current=(unit)
    @@current_unit = unit
  end

  def self.find_by_slug(slug)
    find_by(slug: slug)
  end

  def self.find_by_slug!(slug)
    find_by!(slug: slug)
  end

  def self.find_by_id_or_slug(id_or_slug)
    find_by(id: id_or_slug) || find_by(slug: id_or_slug)
  end

  def from_address
    "#{slug}@#{ENV.fetch('EMAIL_DOMAIN')}"
  end

  def messages
    # members.collect(&:messages)
    Message.where(author_id: members.collect(&:id))
  end

  def membership_for(user)
    members.includes(:parent_relationships, :child_relationships).find_by(user: user)
  end

  def name_and_location
    "#{name} #{location}"
  end

  def next_event
    @next_event ||= events.future.published.order(:starts_at).first
  end

  def payments_enabled?
    payment_account.present? && payment_account.active?
  end

  def planner
    Planner.new(self)
  end

  def default_event_category
    categories.first
  end

  def short_name
    name.split.map { |word| word.numeric? ? word : word.first }.join
  end

  def time_zone
    settings(:locale).time_zone
  end

  # given a datetime, returns the nearest datetime that is within business hours
  def in_business_hours(datetime)
    dt = datetime.in_time_zone(time_zone)
    if dt.hour < BUSINESS_HOURS.first
      dt.change(hour: BUSINESS_HOURS.first, min: 0, sec: 0).utc
    elsif dt.hour >= BUSINESS_HOURS.last
      dt.change(hour: BUSINESS_HOURS.last, min: 0, sec: 0).utc
    else
      datetime
    end
  end

  def datetime_in_business_hours(datetime)
    in_business_hours(datetime)
  end

  def to_s
    name
  end

  # Member tags the unit keeps on its list (Settings > Member Tags), whether or not anyone has
  # them yet, plus any tag already on a member. Sorted A-Z, ignoring case.
  def member_tag_names
    in_use = ActsAsTaggableOn::Tag.joins(:taggings)
      .where(taggings: {taggable_type: "UnitMembership", tenant: id.to_s})
      .distinct.pluck(:name)
    (saved_member_tag_names | in_use).uniq(&:downcase).sort_by(&:downcase)
  end

  def saved_member_tag_names
    JSON.parse(settings(:members).tag_names.presence || "[]")
  rescue JSON::ParserError
    []
  end

  def save_member_tag_names!(names)
    cleaned = names.map { |name| name.to_s.squish }.compact_blank.uniq(&:downcase)
    settings(:members).update!(tag_names: cleaned.sort_by(&:downcase).to_json)
  end

  # acts like .update, but for settings as defined at the top of the class
  def update_settings(params)
    params.each do |key, value|
      settings(key.to_sym).update!(value)
    end
  end

  private

  # TODO: move this somewhere else
  def populate_categories
    EventCategory.seeds.each do |category|
      event_categories.create(
        name:  category.name,
        glyph: category.glyph,
        color: category.color
      )
    end
  end

  def generate_slug
    return if slug.present? || name.blank?

    candidate = base = name.parameterize
    candidate = base + "-#{SecureRandom.hex(6)}" while Unit.where(slug: candidate).exists?

    update(slug: candidate)
  end
end
# rubocop:enable Metrics/ClassLength
