class ChartOfAccount < ApplicationRecord
  belongs_to :parent, class_name: 'ChartOfAccount', optional: true
  has_many :children, class_name: 'ChartOfAccount', foreign_key: 'parent_id' , dependent: :destroy
  has_many :chart_of_account_links, dependent: :destroy

  validates_uniqueness_of :code
  enum area: {
    'B.S': 'B.S',
    'P & L': 'P & L'
  }, _prefix: true

  enum status: {
    debit: 'Debit',
    credit: 'Credit'
  }, _prefix: true

  enum nature: {
    asset: 'Asset',
    liability: 'Liability',
    equity: 'Equity',
    revenue: 'Revenue',
    expense: 'Expense'
  }, _prefix: true

  # def all_children(children_array = {})
  #   children_array[id] = children if children.present?
  #   children.each do |child|
  #     child.all_children(children_array)
  #   end
  #   children_array
  # end

  # def account_tree(node_ids = [])
  #   return if children.blank?

  #   children_hash = {}

  #   node_ids.push(id)
  #   children.each do |child|
  #     node_ids.push(child.id)
  #     next unless node_ids.include?(child.id)

  #     children_hash[child.id] = {
  #       data: child,
  #       children: child.account_tree(node_ids)
  #     }
  #   end
  #   children_hash
  # end

  # def nested_children_hash
  #   children_hash = {}
  #   children.each do |child|
  #     children_hash[child.id] = {
  #       child: child,
  #       children: child.nested_children_hash
  #     }
  #   end
  #   children_hash
  # end

  def self.descendants_tree(parent)
    {
      id: parent.id,
      title: parent.title,
      children: parent.children.map { |child| descendants_tree(child) }
    }
  end

  def self.build_hierarchy(node, depth = 0)
    hierarchy_data = {
      coa: node,
      id: node.id,
      title: node.title,
      parent: node.parent&.title,
      status: node.status,
      code: node.code,
      nature: node.nature,
      area: node.area,
      credit: node.chart_of_account_links.map { |link| link.chartable.get_credit }&.sum,
      debit: node.chart_of_account_links.map { |link| link.chartable.get_debit }&.sum,
      balance: node.chart_of_account_links.map { |link| link.chartable.get_balance }&.sum,
      children: []
    }

    node.children.each do |child|
      hierarchy_data[:children] << build_hierarchy(child, depth + 1)
    end

    hierarchy_data
  end

end
