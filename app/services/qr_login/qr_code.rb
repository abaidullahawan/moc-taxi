# frozen_string_literal: true

module QrLogin
  # The sign-in QR as inline SVG markup.
  #
  # Error correction :h (30%) so the logo laid over the centre by the view
  # (no more than ~20% of the width) never costs a scan. Always dark on white,
  # in light and dark mode alike, and the view adds a white quiet zone around
  # it: phone cameras read dark-on-light far more reliably than an inverted
  # code.
  module QrCode
    module_function

    def svg(url)
      RQRCode::QRCode.new(url, level: :h).as_svg(
        color: '0b1730',
        fill: 'ffffff',
        offset: 0,
        module_size: 6,
        shape_rendering: 'crispEdges',
        standalone: true,
        use_path: true,
        viewbox: true,
        svg_attributes: { class: 'qr-svg', 'aria-hidden' => 'true', focusable: 'false' }
      ).sub(/\A<\?xml[^>]*\?>/, '') # inline in HTML, not a file
    end
  end
end
