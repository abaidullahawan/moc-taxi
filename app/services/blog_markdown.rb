# frozen_string_literal: true

# The small Markdown dialect blog posts (BlogPost#body) are written in, turned
# into HTML for /blogs. No gem: posts need a dozen constructs, and owning the
# parser means nothing a developer pastes can inject script.
#
# Blocks (separated by blank lines):
#   ## Heading / ### Smaller / #### Smallest    (a single # is also h2: the
#                                               post's title is the page's h1)
#   - item / * item                             bulleted list
#   1. item                                     numbered list
#   > quote                                     quote
#   ![caption](https://…/photo.jpg)             image on its own line, captioned
#   ```                                         code block, up to the next ```
#   ---                                         divider
#   anything else                               paragraph (lines are joined)
#
# Inline: **bold**, *italic* or _italic_, `code`, [text](https://…),
# ![alt](https://…).
#
# Everything is HTML-escaped before any markup is added, links and images
# accept only http(s), site-relative and mailto: addresses, and the result
# goes through Rails' sanitizer as well.
module BlogMarkdown
  TAGS = %w[h2 h3 h4 p br strong em code pre a img figure figcaption ul ol li blockquote hr].freeze
  ATTRIBUTES = %w[href src alt title id loading rel target class].freeze
  SAFE_URL = %r{\A(https?://|/(?!/)|#|mailto:)}i

  module_function

  def render(text)
    html = blocks(text.to_s.gsub("\r\n", "\n")).join("\n")
    ActionController::Base.helpers.sanitize(html, tags: TAGS, attributes: ATTRIBUTES)
  end

  # The text without any markup, for summaries and reading time.
  def plain_text(text)
    text.to_s
        .gsub(/^```.*$/, ' ')
        .gsub(/!\[([^\]]*)\]\([^)]*\)/, '\1')
        .gsub(/\[([^\]]*)\]\([^)]*\)/, '\1')
        .gsub(/^\s*(\#{1,6}|>|[-*]|\d+\.)\s+/, '')
        .gsub(/[*_`]/, '')
        .squish
  end

  # Heading ids, for links to a section (/blogs/post#pricing).
  def anchor(text)
    plain_text(text).parameterize.presence || 'section'
  end

  def blocks(text)
    lines = text.split("\n")
    out = []
    used_ids = Hash.new(0)
    i = 0
    while i < lines.size
      line = lines[i]
      stripped = line.strip

      if stripped.empty?
        i += 1
      elsif stripped.start_with?('```')
        code = []
        i += 1
        while i < lines.size && !lines[i].strip.start_with?('```')
          code << lines[i]
          i += 1
        end
        i += 1 # the closing fence
        out << "<pre><code>#{escape(code.join("\n"))}</code></pre>"
      elsif (m = stripped.match(/\A(\#{1,4})\s+(.+?)\s*#*\z/))
        level = [[m[1].size, 2].max, 4].min
        id = anchor(m[2])
        used_ids[id] += 1
        id = "#{id}-#{used_ids[id]}" if used_ids[id] > 1
        out << %(<h#{level} id="#{id}">#{inline(m[2])}</h#{level}>)
        i += 1
      elsif stripped.match?(/\A(-{3,}|\*{3,}|_{3,})\z/)
        out << '<hr>'
        i += 1
      elsif (m = stripped.match(/\A!\[([^\]]*)\]\(\s*(\S+?)\s*\)\z/)) && safe_url?(m[2])
        caption = m[1].strip
        out << "<figure>#{image(m[2], caption)}#{"<figcaption>#{inline(caption)}</figcaption>" if caption.present?}</figure>"
        i += 1
      elsif stripped.start_with?('>')
        quote = []
        while i < lines.size && lines[i].strip.start_with?('>')
          quote << lines[i].strip.sub(/\A>\s?/, '')
          i += 1
        end
        paragraphs = quote.join("\n").split(/\n{2,}|\n(?=\s*\n)/).map { |p| "<p>#{inline(p.split("\n").join(' '))}</p>" }
        out << "<blockquote>#{paragraphs.join}</blockquote>"
      elsif stripped.match?(/\A[-*]\s+/) || stripped.match?(/\A\d+[.)]\s+/)
        ordered = stripped.match?(/\A\d+[.)]\s+/)
        marker = ordered ? /\A\s*\d+[.)]\s+/ : /\A\s*[-*]\s+/
        other = ordered ? /\A\s*[-*]\s+/ : /\A\s*\d+[.)]\s+/
        items = []
        # Up to a blank line or the other kind of list; a line without a
        # marker continues the item above.
        while i < lines.size && lines[i].strip.present? && !lines[i].match?(other)
          if lines[i].match?(marker) || items.empty?
            items << lines[i].sub(marker, '')
          else
            items[-1] = "#{items[-1]} #{lines[i].strip}"
          end
          i += 1
        end
        tag = ordered ? 'ol' : 'ul'
        out << "<#{tag}>#{items.map { |item| "<li>#{inline(item.strip)}</li>" }.join}</#{tag}>"
      else
        para = []
        while i < lines.size && lines[i].strip.present? && !block_start?(lines[i].strip)
          para << lines[i].strip
          i += 1
        end
        if para.empty? # a line that looked like a block start but was not one (an unsafe image)
          para << stripped
          i += 1
        end
        out << "<p>#{inline(para.join(' '))}</p>"
      end
    end
    out
  end

  def block_start?(line)
    line.start_with?('```', '>') || line.match?(/\A(\#{1,4})\s+/) || line.match?(/\A[-*]\s+/) ||
      line.match?(/\A\d+[.)]\s+/) || line.match?(/\A(-{3,}|\*{3,}|_{3,})\z/) || line.match?(/\A!\[[^\]]*\]\(\S+\)\z/)
  end

  # Escaped first; code spans are set aside so nothing inside them is marked up.
  def inline(text)
    codes = []
    html = escape(text).gsub(/`([^`]+)`/) do
      codes << "<code>#{Regexp.last_match(1)}</code>"
      "\u0000#{codes.size - 1}\u0000"
    end
    html = html.gsub(/!\[([^\]]*)\]\(\s*(\S+?)\s*\)/) do
      alt, url = Regexp.last_match(1), Regexp.last_match(2)
      safe_url?(url) ? image(url, alt, escaped: true) : alt
    end
    html = html.gsub(/\[([^\]]+)\]\(\s*(\S+?)\s*\)/) do
      label, url = Regexp.last_match(1), Regexp.last_match(2)
      next label unless safe_url?(url)

      external = url.match?(%r{\Ahttps?://}i)
      %(<a href="#{url}"#{' target="_blank" rel="noopener"' if external}>#{label}</a>)
    end
    html = html.gsub(/\*\*(?=\S)(.+?)(?<=\S)\*\*/, '<strong>\1</strong>')
               .gsub(/(?<![*\w])\*(?=\S)(.+?)(?<=\S)\*(?![*\w])/, '<em>\1</em>')
               .gsub(/(?<![_\w])_(?=\S)(.+?)(?<=\S)_(?![_\w])/, '<em>\1</em>')
    html.gsub(/\u0000(\d+)\u0000/) { codes[Regexp.last_match(1).to_i] }
  end

  # url (and alt, unless already escaped) arrive raw from the post.
  def image(url, alt, escaped: false)
    url = escape(url) unless escaped
    alt = escape(alt) unless escaped
    %(<img src="#{url}" alt="#{alt}" loading="lazy">)
  end

  def safe_url?(url)
    CGI.unescapeHTML(url.to_s).match?(SAFE_URL)
  end

  def escape(text)
    ERB::Util.html_escape(text.to_s)
  end
end
