class PlotDivision < ApplicationRecord
  belongs_to :plot_division_able, polymorphic: true
end
