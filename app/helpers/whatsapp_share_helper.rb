# frozen_string_literal: true

# "Share on WhatsApp" for sale, purchase, expense, payment and ledger documents.
# Both helpers return nil for any other record, so shared menus (crm_row_menu is
# also used by expense types, products, users…) can call them unconditionally.
# The link goes through WhatsappSharesController, which builds the message on
# click — see WhatsappShare. data-whatsapp-share hands the click to
# layouts/shared/_whatsapp_share, which only opens WhatsApp when there is a
# number to send to.
module WhatsappShareHelper
  def whatsapp_share_path_for(record)
    key = record && WhatsappShare.key_for(record)
    key && whatsapp_share_path(document: key, id: record.id)
  end

  # An item for a .crm-menu row menu.
  def whatsapp_share_menu_item(record, css_class: 'crm-menu-item')
    path = whatsapp_share_path_for(record)
    return unless path

    link_to path, class: css_class, target: '_blank', rel: 'noopener',
                  data: { turbo: false, whatsapp_share: true }, title: 'Share on WhatsApp' do
      safe_join([content_tag(:i, '', class: 'fab fa-whatsapp', 'aria-hidden': true), 'Share on WhatsApp'])
    end
  end

  # An action for crm_record_header's `actions:` list.
  def whatsapp_share_action(record)
    path = whatsapp_share_path_for(record)
    return unless path

    { label: 'WhatsApp', icon: 'fa-whatsapp', icon_family: 'fab', style: 'ghost',
      path: path, target: '_blank', data: { turbo: false, whatsapp_share: true } }
  end

  # "Send PDF on WhatsApp": the document's PDF itself, sent from the company's
  # linked number (WhatsappDelivery). pdf_path is the link the screen's own
  # Export PDF item uses, so the party gets the same PDF; render this next to
  # that item, inside the same download-permission check.
  def whatsapp_pdf_menu_item(record, pdf_path, css_class: 'crm-menu-item')
    data = whatsapp_pdf_data(record, pdf_path)
    return unless data

    link_to '#', class: css_class, data: data, title: 'Send the PDF to the party on WhatsApp' do
      safe_join([content_tag(:i, '', class: 'fab fa-whatsapp', 'aria-hidden': true), 'Send PDF on WhatsApp'])
    end
  end

  # The same, as an action for crm_record_header's `actions:` list. No :path,
  # so the header renders a <button> for the click handler.
  def whatsapp_pdf_action(record, pdf_path)
    data = whatsapp_pdf_data(record, pdf_path)
    return unless data

    { label: 'Send PDF', icon: 'fa-whatsapp', icon_family: 'fab', style: 'ghost', data: data }
  end

  # "Send ledger on WhatsApp" for a users / staffs row (WhatsappLedger). The
  # click asks for the date range first (layouts/shared/_whatsapp_share). nil
  # for any other record, or a user who cannot read that ledger.
  def whatsapp_ledger_menu_item(record, css_class: 'crm-menu-item')
    key = record && WhatsappLedger.key_for(record)
    return unless key && WhatsappShare.readable?(@all_permissions, WhatsappLedger::PARTIES[key][:ledger])

    link_to '#', class: css_class, title: 'Send their ledger for a date range to them on WhatsApp',
                 data: { turbo: false, whatsapp_ledger: whatsapp_ledger_path(party: key, id: record.id),
                         whatsapp_ledger_name: record.try(:name).to_s.strip.presence || "##{record.id}" } do
      safe_join([content_tag(:i, '', class: 'fab fa-whatsapp', 'aria-hidden': true), 'Send ledger on WhatsApp'])
    end
  end

  # The badge on a users / staffs row's photo, hidden until the page has asked
  # whether the party is on WhatsApp (whatsapp_presence_attrs on the table).
  def whatsapp_presence_badge(record)
    content_tag(:span, class: 'crm-avatar-wa', hidden: true, title: 'On WhatsApp',
                       data: { whatsapp_presence_id: record.id }) do
      safe_join([content_tag(:i, '', class: 'fab fa-whatsapp', 'aria-hidden': true),
                 content_tag(:span, 'On WhatsApp', class: 'crm-sr')])
    end
  end

  # Data attribute for the <table> whose rows carry whatsapp_presence_badge.
  def whatsapp_presence_attrs(party)
    { 'data-whatsapp-presence' => whatsapp_ledger_presence_path(party: party) }
  end

  private

  def whatsapp_pdf_data(record, pdf_path)
    key = record && WhatsappShare.key_for(record)
    return unless key && pdf_path

    { turbo: false, whatsapp_pdf: whatsapp_pdf_path(document: key, id: record.id), whatsapp_pdf_source: pdf_path }
  end
end
