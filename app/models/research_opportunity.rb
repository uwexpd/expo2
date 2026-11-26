class ResearchOpportunity < ApplicationRecord
  self.per_page = 20
  before_validation :cap_end_date_at_submission_anniversary
  belongs_to :submitted_person, :class_name => "Person", :foreign_key => "submitted_person_id"

  validates_presence_of :name, :title, :email, :department, :description, :requirements, :research_area1
  validates_format_of   :email, :with => /\A([^@\s]+)@((?:[-a-z0-9]+\.)+[a-z]{2,})\Z/i  
  validates_presence_of :end_date, :message => "(auto-remove date) can't be blank."
  validate :end_date_cannot_be_in_the_past, if: :require_validations?
  validates :how_to_apply, presence: true, unless: :active?
  
  scope :active, -> { where('active = 1 AND (ISNULL(end_date) OR end_date > CURDATE())')}
  scope :expired, -> { where('active = 1 AND (ISNULL(end_date) OR end_date <= CURDATE())') }

  attr_accessor :require_validations

  def require_validations?
    require_validations
  end

  def area_name(area_id)
    ResearchArea.find(area_id).name rescue nil
  end

  def availability_color
    case availability
    when "Available Until Filled"
      'lavender'
    when "Available All Year"
      'teal'
    when "Available Quarterly"
      'dark_gold'
    when "Other"
    end    
  end
  
  private 
  
  def end_date_cannot_be_in_the_past
    errors.add(:end_date, "(auto-remove date) can't be in the past") if !end_date.blank? and end_date < Date.today
  end

  def cap_end_date_at_submission_anniversary
    return if submitted_at.blank? || end_date.blank?

    latest_end_date = submitted_at.to_date + 1.year
    self.end_date = latest_end_date if end_date.to_date > latest_end_date
  end
  
end
