# frozen_string_literal: true

# A place stock is held and documents are made: a shop, a warehouse.
#
# products.stock / items.stock stay the company's total. The first branch
# (.main) holds the remainder -- the total less every other branch's
# BranchStock row -- so it has no rows of its own, and a branch_id of NULL
# names it on every table: everything made before branches existed is the
# main branch's, and so is any stock change made without naming a branch
# (BranchStock.within). A document made since names its branch, the main one
# too; read documents through .column_values, which adds the NULL for the
# main branch, and compare branch ids with .same?.
#
# Branch screens and pickers only show once there are two active branches
# (.multiple?); with one, nothing changes.
class Branch < ApplicationRecord
  acts_as_paranoid
  has_paper_trail ignore: [:updated_at]

  has_many :branch_users, dependent: :delete_all
  has_many :branch_stocks, dependent: :delete_all

  scope :active, -> { where(active: true) }
  scope :ordered, -> { order(Arel.sql('position IS NULL, position'), :id) }

  before_validation :normalize_title
  validates :title, presence: true
  validate :title_must_be_unique
  validate :main_stays_active, if: :main?
  before_destroy :refuse_destroy, prepend: true

  after_commit :forget_cached

  class << self
    # Whether this tenant has the tables (its migration ran).
    def available?
      connection.schema_cache.data_source_exists?(table_name)
    rescue ActiveRecord::ActiveRecordError
      false
    end

    # The first branch: the remainder of the total, NULL in branch_id columns.
    def main
      cached(:main) { available? ? with_deleted.order(:id).first : nil }
    end

    def main_id
      main&.id
    end

    # The main branch, made when a tenant first needs one (the branches page,
    # adding a second branch).
    def ensure_main!
      main || create!(title: 'Main branch').tap { forget_cached }
    end

    # Two or more active branches: branch pickers, columns and filters show.
    def multiple?
      cached(:multiple) { available? && active.count > 1 }
    end

    # Active branches, main first then by position.
    def choices
      cached(:choices) { available? ? active.ordered.to_a.sort_by { |b| b.main? ? 0 : 1 } : [] }
    end

    # What a branch_id column holds for +id+: nil for the main branch (or
    # none), the id for any other.
    def stored_id(id)
      id = id.presence&.to_i
      id.nil? || id == main_id ? nil : id
    end

    # +id+ as a choice's value: the main branch's id for nil.
    def public_id(id)
      stored_id(id) || main_id
    end

    def same?(a, b)
      stored_id(a) == stored_id(b)
    end

    # A branch_id column's title (nil = the main branch).
    def title_for(id)
      cached(:titles) { available? ? with_deleted.pluck(:id, :title).to_h : {} }[public_id(id)]
    end

    # +ids+ (public ids) as BranchStock knows them: nil for the main branch.
    def stored_ids(ids)
      Array(ids).map { |id| stored_id(id) }.uniq
    end

    # The values a document's branch_id column holds for +ids+ (public ids):
    # the ids, and NULL too for the main branch -- documents made before
    # branches existed name none.
    def column_values(ids)
      values = Array(ids).compact.map(&:to_i).uniq
      values.include?(main_id) ? values + [nil] : values
    end

    def forget_cached
      Current.branch_cache&.delete(cache_key)
    end

    private

    # Per tenant database, for the request (or job) -- Current resets between them.
    def cached(name)
      store = (Current.branch_cache ||= {})
      bucket = (store[cache_key] ||= {})
      return bucket[name] if bucket.key?(name)

      bucket[name] = yield
    end

    def cache_key
      connection_db_config.database
    end
  end

  def main?
    persisted? && id == self.class.main_id
  end

  # This branch's users' ids (the tenant knows them by id only: users live in
  # the main database).
  def user_ids
    branch_users.pluck(:user_id)
  end

  def users
    User.where(id: user_ids)
  end

  private

  def normalize_title
    self.title = title.squish if title.present?
  end

  def title_must_be_unique
    return if title.blank?

    scope = Branch.where('LOWER(title) = ?', title.downcase)
    scope = scope.where.not(id: id) if persisted?
    errors.add(:title, 'is already a branch') if scope.exists?
  end

  def main_stays_active
    errors.add(:active, 'cannot be turned off for the main branch') unless active
  end

  # The main branch holds the remainder and cannot go; another goes only
  # empty, so no stock is left in a branch nobody can pick.
  def refuse_destroy
    if main?
      errors.add(:base, 'The main branch cannot be archived.')
    elsif branch_stocks.where.not(quantity: 0).exists?
      errors.add(:base, "#{title} still holds stock: transfer it to another branch first.")
    else
      return
    end
    throw :abort
  end

  def forget_cached
    self.class.forget_cached
  end
end
