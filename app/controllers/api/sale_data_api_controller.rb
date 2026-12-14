module Api
    class SaleDataApiController < ApplicationController
      skip_before_action :authenticate_user!, only: [:new]
      skip_before_action :verify_authenticity_token, only: [:new]
      def new
        if params[:sale_data_api]
          params[:sale_data_api].each do |data|
            @remark = Remark.new
            @remark.remarkable_type = 'PosSetting'
            @remark.remarkable_id = PosSetting.last.id
            @remark.extra_data = data
            @remark.from_cnic = data["Token ID"]
            @remark.user = data["Nozzel no"]
            @remark.from_phone = data["product no"]
            @remark.body = data["liter"]
            @remark.comment = data["Reading liter"]
            @remark.remark_type = data["time"]
            @remark.message = data["status"]
            @remark.save
          end
        end
        render json: { message: "New sale data form or object", status: "success" }
      end
    end
end

        # Parameters: {"sale_data_api"=>{"_json"=>[
        # {"response"=>"\"T209N6G1R1000000L39P25375Z11715494E\"", 
        # "Token ID"=>209, "Nozzel no"=>6, "product no"=>1, "price"=>100.0, 
        # "liter"=>0.39, "price per liter"=>253.75, "Reading liter"=>117154.94, "time"=>"2025-05-28, 10:01", "status"=>nil}]}}I, [2025-07-20T14:18:45.615370 #3743051]  INFO -- : [368d4515-5710-460a-9a47-a29683445b10] Completed 401 Unauthorized in 1ms (ActiveRecord: 0.0ms | Allocations: 216)

def remark_params
  params.require(:remark).permit(:user, :from_phone, :from_cnic, :body, :message, :comment, :remark_type, :remarkable_id, :remarkable_type,:created_at)
end
