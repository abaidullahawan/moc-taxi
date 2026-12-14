# The Reports tab's saved exports, for every module.
#
# 49 controllers each carried their own copy of the file listing, and 48 their
# own download_file / delete_file, all reading public/pdfs and public/csvs. The
# copies are gone; ExportStore now owns where the files are, and these are the
# one implementation of the three.
#
# download_file / delete_file used to join params[:file_name] onto the
# directory as given, so a "../" in it reached any file the app could read.
# ExportStore.find reduces it to a bare file name first.
module ExportFiles
  extend ActiveSupport::Concern

  # Paths of this module's saved exports of one kind (:pdf or :csv). A user
  # under a sales / purchase history limit (HistoryAccess) sees only the ones
  # they made: one made by someone without the limit can hold older documents.
  def export_file_paths(kind, controller_dir = "#{@table_name}_controller")
    paths = ExportStore.paths(kind, super_admin_company_name, controller_dir)
    return paths if history_floor.nil?

    own = own_export_files
    paths.select { |path| own.include?(File.basename(path)) }
  end

  # ?inline=1 opens the file in the browser (the Reports tab's "view" link);
  # otherwise it is downloaded.
  def download_file
    path = saved_export_path
    return redirect_back(fallback_location: root_path, alert: 'File not found') if path.nil?

    # Saved as "<name>--<8 chars>.pdf" so same-named exports do not overwrite
    # each other (PdfExportService.html_job, BackgroundPdf); sent as "<name>.pdf".
    send_file path,
              type: Mime::Type.lookup_by_extension(File.extname(path).delete('.')).to_s,
              disposition: params[:inline].present? ? 'inline' : 'attachment',
              filename: File.basename(path).sub(/--[A-Za-z0-9_-]{8}(?=\.\w+\z)/, '')
  end

  def delete_file
    path = saved_export_path
    if path
      File.delete(path)
      flash[:notice] = "#{File.basename(path)} was deleted successfully."
    else
      flash[:alert] = 'File not found.'
    end

    redirect_back fallback_location: root_path
  end

  private

  def saved_export_path
    path = ExportStore.find(super_admin_company_name, "#{controller_name}_controller", params[:file_name])
    return path if path.nil? || history_floor.nil?

    own_export_files.include?(File.basename(path)) ? path : nil
  rescue ArgumentError
    nil
  end

  # The saved files of the exports this user made in this company.
  def own_export_files
    @own_export_files ||= ExportStore.user_exports(super_admin_company_name, current_user&.id, limit: 10_000)
                                     .filter_map { |meta| meta['file'] }.to_set
  end
end
