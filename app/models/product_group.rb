class ProductGroup < ApplicationRecord
    has_many :products
    has_many :items
    has_many :raw_products
    enum group: %i[Product Item RawProduct]
end
