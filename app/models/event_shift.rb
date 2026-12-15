# A time slot (a.k.a. shift) within an event. Members sign up for any subset of an event's
# slots via EventRsvp#event_shift_ids. A slot can have its own times and, like the event
# itself, minimum adult and youth headcounts (more is fine; these are floors, not caps).
class EventShift < ApplicationRecord
  belongs_to :event

  validate :name_or_start_time_present
  validate :ends_after_start
  validates :min_headcount_adult, :min_headcount_youth,
            numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true

  # Ordered by start time; slots without times keep the order they were added.
  scope :chronological, -> { order(Arel.sql("event_shifts.starts_at ASC NULLS LAST, event_shifts.id ASC")) }

  # "Setup (8–11 AM)", "8–11 AM", or just the name for slots without times.
  def display_name
    times = time_range_label
    return name if times.blank?
    return times if name.blank?

    "#{name} (#{times})"
  end

  def time_range_label
    return nil unless starts_at

    start_local = local(starts_at)
    return format_time(start_local) unless ends_at

    end_local = local(ends_at)
    same_meridian = start_local.strftime("%p") == end_local.strftime("%p")
    start_label = same_meridian ? format_time(start_local, meridian: false) : format_time(start_local)
    "#{start_label}–#{format_time(end_local)}"
  end

  def accepted_rsvps
    rsvps = event.rsvps.accepted
    rsvps.select { |rsvp| rsvp.event_shift_ids.include?(id) }
  end

  def attendees
    accepted_rsvps.map(&:member)
  end

  # --- headcounts -------------------------------------------------------------------------

  def requires_headcount?
    min_headcount_adult.to_i.positive? || min_headcount_youth.to_i.positive?
  end

  def adult_headcount
    accepted_rsvp_scope.adult.count
  end

  def youth_headcount
    accepted_rsvp_scope.youth.count
  end

  def adults_needed
    shortfall(min_headcount_adult, adult_headcount)
  end

  def youth_needed
    shortfall(min_headcount_youth, youth_headcount)
  end

  def headcount_met?
    adults_needed.zero? && youth_needed.zero?
  end

  private

  def accepted_rsvp_scope
    event.event_rsvps.accepted.where(":shift_id = ANY(event_rsvps.event_shift_ids)", shift_id: id)
  end

  def shortfall(minimum, count)
    return 0 unless minimum.to_i.positive?

    [minimum - count, 0].max
  end

  def local(time)
    zone = event&.unit&.time_zone
    zone.present? ? time.in_time_zone(zone) : time
  end

  def format_time(time, meridian: true)
    pattern = time.min.zero? ? "%-l" : "%-l:%M"
    pattern += " %p" if meridian
    time.strftime(pattern)
  end

  def name_or_start_time_present
    return if name.present? || starts_at.present?

    errors.add(:base, "Each time slot needs a name or a start time")
  end

  def ends_after_start
    return unless starts_at && ends_at && ends_at <= starts_at

    errors.add(:ends_at, "must be after the start time")
  end
end
