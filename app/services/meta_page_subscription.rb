# frozen_string_literal: true

# The app's webhook subscription on one Facebook Page, shared by Lead
# Automations (LeadFlow: 'leadgen') and the Messenger / Instagram inbox
# (SocialPage: MetaGraph::MESSAGING_FIELDS).
#
# Meta keeps one list of fields per Page and app, and POSTing a list replaces
# it, so neither feature may subscribe or unsubscribe on its own: turning the
# inbox on would drop 'leadgen', and pausing the last automation would cut the
# inbox off. .refresh works out what both still need and sets exactly that.
module MetaPageSubscription
  module_function

  # leadgen: true / false when the caller knows (an automation being switched
  # on before it is saved active, or the last one going), nil = look it up.
  def fields_for(page_id, leadgen: nil)
    leadgen = LeadFlow.active.exists?(page_id: page_id.to_s) if leadgen.nil?
    fields = []
    fields << 'leadgen' if leadgen
    fields.concat(MetaGraph::MESSAGING_FIELDS) if SocialPage.enabled.exists?(page_id: page_id.to_s)
    fields
  end

  # Sets the Page's fields with token (any Page token for it); none left =
  # the app unsubscribes from the Page. Raises MetaGraph::Error.
  def refresh(page_id, token, **opts)
    return if page_id.blank? || token.blank?

    fields = fields_for(page_id, **opts)
    graph = MetaGraph.new(token)
    fields.empty? ? graph.unsubscribe_page(page_id) : graph.subscribe_page(page_id, fields)
    fields
  end
end
