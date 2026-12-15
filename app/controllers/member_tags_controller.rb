# frozen_string_literal: true

# Settings > Member Tags: the unit's list of member tags (patrols, dens, roles...). Admins can
# add a tag before anyone has it, rename one (renaming onto an existing tag merges the two,
# which is how a misspelled tag gets fixed), or remove one from the list and from every member.
class MemberTagsController < UnitContextController
  before_action :authorize_unit_admin

  def index
    @tag_names = current_unit.member_tag_names
    @counts = member_tag_counts
  end

  def create
    name = params[:name].to_s.squish
    if name.present?
      current_unit.save_member_tag_names!(current_unit.saved_member_tag_names + [name])
      flash[:notice] = "Added \"#{name}\"."
    end
    redirect_to unit_member_tags_path(current_unit)
  end

  def rename
    from = params[:from].to_s.squish
    to = params[:to].to_s.squish
    if from.present? && to.present? && from != to
      members_tagged(from).each do |member|
        member.tag_list.remove(from)
        member.tag_list.add(to)
        member.save!
      end
      saved = current_unit.saved_member_tag_names.reject { |name| name.casecmp?(from) }
      current_unit.save_member_tag_names!(saved + [to])
      flash[:notice] = "Renamed \"#{from}\" to \"#{to}\"."
    end
    redirect_to unit_member_tags_path(current_unit)
  end

  def remove
    name = params[:name].to_s.squish
    if name.present?
      members_tagged(name).each do |member|
        member.tag_list.remove(name)
        member.save!
      end
      current_unit.save_member_tag_names!(current_unit.saved_member_tag_names.reject { |n| n.casecmp?(name) })
      flash[:notice] = "Removed \"#{name}\"."
    end
    redirect_to unit_member_tags_path(current_unit)
  end

  private

  def authorize_unit_admin
    authorize current_unit, :edit?
  end

  def members_tagged(name)
    current_unit.memberships.includes(:tags).select do |member|
      member.tag_list.any? { |tag| tag.casecmp?(name) }
    end
  end

  def member_tag_counts
    current_unit.memberships.includes(:tags).reject(&:status_inactive?)
      .flat_map { |member| member.tags.map { |tag| tag.name.downcase } }.tally
  end
end
