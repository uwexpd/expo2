class ApplicationReviewRoundDecision < ApplicationRecord
  belongs_to :application_for_offering
  belongs_to :committee_review,
             class_name: 'ApplicationReviewer',
             foreign_key: :application_reviewer_id,
             inverse_of: :round_decision
  belongs_to :application_review_decision_type

  validates :review_round, numericality: { only_integer: true, greater_than: 0 }
  validates :review_round, uniqueness: { scope: :application_for_offering_id }
  validates :application_reviewer_id, uniqueness: true
  validate :committee_review_matches_round

  private

  def committee_review_matches_round
    return unless committee_review

    unless committee_review.committee_score? &&
           committee_review.application_for_offering_id == application_for_offering_id &&
           committee_review.review_round == review_round
      errors.add(:application_reviewer_id, 'must reference the committee score for this application and round')
    end
  end
end