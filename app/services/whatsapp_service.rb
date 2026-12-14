# app/services/whatsapp_service.rb
class WhatsappService
  include HTTParty
  base_uri 'https://graph.facebook.com/v16.0/103473752766178'
  def initialize(access_token)
    @access_token = access_token
  end
  def send_message(phone_number, message)
    response = self.class.post(
      '/messages',
      headers: {
        'Authorization' => "Bearer #{@access_token}",
        'Content-Type' => 'application/json'
      },
      body: {
        "messaging_product": "whatsapp", "recipient_type": "individual", "to": "923034015601", "type": "text", "text":{ "body": "Gdasfkljsdajfiasd"}
      }.to_json
    )
    response.parsed_response
  end
end