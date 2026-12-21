class AddReviewRoundToApplicationReviewers < ActiveRecord::Migration[6.1]
  def change
    add_column :application_reviewers, :review_round, :integer, null: false, default: 1

    add_index :application_reviewers,
              [:application_for_offering_id, :review_round, :committee_member_id],
              unique: true, name: 'idx_app_reviewers_app_round_member'
    add_index :application_reviewers,
              [:application_for_offering_id, :review_round, :offering_reviewer_id],
              unique: true, name: 'idx_app_reviewers_app_round_offering_reviewer'
  end
end