class CreateApplicationReviewRoundDecision < ActiveRecord::Migration[6.1]
  def change
    create_table :application_review_round_decisions, id: :integer do |t|
      t.integer :application_for_offering_id, null: false
      t.integer :application_reviewer_id, null: false
      t.integer :review_round, null: false
      t.integer :application_review_decision_type_id, null: false
      t.timestamps null: false
    end

    add_index :application_review_round_decisions,
              [:application_for_offering_id, :review_round],
              unique: true,
              name: 'idx_review_round_decisions_app_round'
    add_index :application_review_round_decisions,
              :application_reviewer_id,
              unique: true,
              name: 'idx_review_round_decisions_reviewer'
    add_index :application_review_round_decisions,
              :application_review_decision_type_id,
              name: 'idx_review_round_decisions_type'

    add_foreign_key :application_review_round_decisions, :application_for_offerings
    add_foreign_key :application_review_round_decisions, :application_reviewers
    add_foreign_key :application_review_round_decisions, :application_review_decision_types
  end
end
