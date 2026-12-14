$(document).ready(function () {
  $(document).on("click", ".select-all-checkbox", function () {
    var $container = $(this).closest(".bootstrap-table");
    if ($container.length === 0) {
      $container = $(this).closest("table");
    }
    var cbxs = $container.find('input[name="object_ids[]"]');
    if ($(this).is(":checked")) {
      cbxs.prop("checked", true);
    } else {
      cbxs.prop("checked", false);
    }
  });

  $(document).on("click", ".delete-selected", function () {
    var object_ids = $('input[name="object_ids[]"]:checked');
    var ids = object_ids
      .map(function (i, e) {
        return e.value;
      })
      .toArray();
    var table_name = $(this).val();
    var delete_type = $(this).data("delete-type");
    var text_data = "Are you sure you want to delete this item?";

    dataConfirmModal.confirm({
      title: "Please confirm",
      text: text_data,
      commit: "Yes, I'm sure",
      cancel: "Cancel",
      confirmButtonClass: "btn-danger",
      onConfirm: function () {
        if (object_ids.length > 0) {
          $.ajax({
            url: "/bulk_delete_data",
            type: "POST",
            data: {
              ids: ids,
              table_name: table_name,
              delete_type: delete_type || 'soft'
            },
            success: function (response) {
              if (response.status === "ok") {
                object_ids.closest("tr").addClass("d-none");
              }
              $(".custom-alert-text").text(response.message);
              $("#custom-alert").removeClass("d-none");
            },
            error: function () {
              $(".custom-alert-text").text("Record can't be deleted.");
              $("#custom-alert").removeClass("d-none");
            },
          });
        } else {
          $(".custom-alert-text").text("Please select some records first.");
          $("#custom-alert").removeClass("d-none");
        }
      },
      onCancel: function () {
        console.log("User cancelled bulk delete");
      }
    });

    
  });

  $(document).on("click", ".restore-selected", function () {
    var object_ids = $('input[name="object_ids[]"]:checked');
    var ids = object_ids
      .map(function (i, e) {
        return e.value;
      })
      .toArray();
    var table_name = $(this).val();
    var text_data = "Are you sure you want to restore these item?";

    dataConfirmModal.confirm({
      title: "Please confirm",
      text: text_data,
      commit: "Yes, I'm sure",
      cancel: "Cancel",
      confirmButtonClass: "btn-danger",
      onConfirm: function () {
        if (object_ids.length > 0) {
          $.ajax({
            url: "/bulk_restore_data",
            type: "POST",
            data: {
              ids: ids,
              table_name: table_name,
            },
            success: function (response) {
              if (response.status === "ok") {
                object_ids.closest("tr").addClass("d-none");
              }
              $(".custom-alert-text").text(response.message);
              $("#custom-alert").removeClass("d-none");
            },
            error: function () {
              $(".custom-alert-text").text("Record can't be deleted.");
              $("#custom-alert").removeClass("d-none");
            },
          });
        } else {
          $(".custom-alert-text").text("Please select some records first.");
          $("#custom-alert").removeClass("d-none");
        }
      },
      onCancel: function () {
        console.log("User cancelled bulk delete");
      }
    });

    
  });

  // Bulk Assign Agent functionality
  $(document).on("click", ".assign-agent-selected", function () {
    var object_ids = $('input[name="object_ids[]"]:checked');
    var ids = object_ids
      .map(function (i, e) {
        return e.value;
      })
      .toArray();

    if (ids.length === 0) {
      $(".custom-alert-text").text("Please select at least one lead first.");
      $("#custom-alert").removeClass("d-none");
      return false;
    }

    // Update the selected leads count in modal
    var countText = ids.length === 1 ? "1 lead selected" : ids.length + " leads selected";
    $("#selectedLeadsCount").html('<i class="fa fa-info-circle mr-2"></i>' + countText);
    
    // Reset agent selection
    $("#bulkAgentSelect").val('').trigger('chosen:updated');
    
    // Store the IDs in a data attribute on the confirm button
    $("#confirmBulkAssign").data('lead-ids', ids);
  });

  $(document).on("click", "#confirmBulkAssign", function () {
    var ids = $(this).data('lead-ids');
    var agent_id = $("#bulkAgentSelect").val();

    if (!agent_id || agent_id === '') {
      $(".custom-alert-text").text("Please select an agent.");
      $("#custom-alert").removeClass("d-none");
      return false;
    }

    if (!ids || ids.length === 0) {
      $(".custom-alert-text").text("Please select at least one lead first.");
      $("#custom-alert").removeClass("d-none");
      return false;
    }

    // Disable button during request
    $(this).prop('disabled', true).html('<i class="fa fa-spinner fa-spin mr-2"></i>Assigning...');

    var bulkAssignUrl =
      ($("#bulkAssignAgentModal").attr("data-bulk-assign-url") || "").toString().trim() ||
      "/crms/bulk_assign_agent";

    $.ajax({
      url: bulkAssignUrl,
      type: "POST",
      dataType: "json",
      data: {
        ids: ids,
        agent_id: agent_id
      },
      success: function (response) {
        if (response.status === "ok") {
          // Close modal
          $("#bulkAssignAgentModal").modal('hide');
          
          // Show success message
          $(".custom-alert-text").text(response.message);
          $("#custom-alert").removeClass("d-none").removeClass("alert-danger").addClass("alert-success");
          
          // Reload page after a short delay to show updated assignments
          setTimeout(function() {
            window.location.reload();
          }, 1500);
        } else {
          $(".custom-alert-text").text(response.message || "An error occurred while assigning agents.");
          $("#custom-alert").removeClass("d-none").removeClass("alert-success").addClass("alert-danger");
          $("#confirmBulkAssign").prop('disabled', false).html('<i class="fa fa-check mr-2"></i>Assign Agent');
        }
      },
      error: function (xhr) {
        var errorMessage = "An error occurred while assigning agents.";
        if (xhr.responseJSON && xhr.responseJSON.message) {
          errorMessage = xhr.responseJSON.message;
        }
        $(".custom-alert-text").text(errorMessage);
        $("#custom-alert").removeClass("d-none").removeClass("alert-success").addClass("alert-danger");
        $("#confirmBulkAssign").prop('disabled', false).html('<i class="fa fa-check mr-2"></i>Assign Agent');
      }
    });
  });

  // Initialize chosen-select for modal when it's shown
  $('#bulkAssignAgentModal').on('shown.bs.modal', function () {
    if (!$("#bulkAgentSelect").next().hasClass('chosen-container')) {
      $("#bulkAgentSelect").chosen({
        width: '100%',
        allow_single_deselect: true
      });
    }
  });

  // Reset modal when closed
  $('#bulkAssignAgentModal').on('hidden.bs.modal', function () {
    $("#bulkAgentSelect").val('').trigger('chosen:updated');
    $("#selectedLeadsCount").html('<i class="fa fa-info-circle mr-2"></i>Please select at least one lead first.');
    $("#confirmBulkAssign").prop('disabled', false).html('<i class="fa fa-check mr-2"></i>Assign Agent').data('lead-ids', []);
  });
  

  $(".email-fields").keydown(function (e) {
    if (e.keyCode == 13) {
      e.preventDefault();
      $(".email-send-btn").click();
    }
  });

  $(document).on("keyup", ".challan-no-value", function () {
    var party_id = $(".inward-party-name").val();
    var product_id = $(this)
      .closest(".challan-stock-container")
      .find(".inward-product")
      .val();
    var marka_no = $(this)
      .closest(".challan-stock-container")
      .find(".inward-marka")
      .val();
    var challan_no = $(this).val();

    $.ajax({
      url: "/order_inwards/check_duplicate_challan",
      type: "GET",
      data: {
        challan_no: challan_no,
        marka_no: marka_no,
        product_id: product_id,
        party_id: party_id,
      },
      dataType: "script",
      success: function (result) {
        var result_data = JSON.parse(result).toString();
        if (result_data.length > 0) {
          window.alert("Same challan already present!");
        }
      },
      error: function () {},
    });

    if ($(this).val().includes("/")) {
      value_for_stocks = $(this).val().split("/")[1].split("(")[0];
      $(this)
        .closest(".challan-stock-container")
        .find(".stock-value")
        .val(value_for_stocks);
    } else {
      $(this).closest(".challan-stock-container").find(".stock-value").val(0);
    }
  });
});

function chosenSelectRequired() {
  $(".submit-btn").on("click", function () {
    var chosenSelects = $(".chosen-select");
    $(".chosen-error-message").remove();
    chosenSelects.each(function () {
      var select = $(this);
      var chosenContainer = select.next(".chosen-container");

      if (!select.val() && select.is("[required]")) {
        chosenContainer.find('input[type="text"]').attr("required", true);
        var errorElement = $(
          '<div class="chosen-error-message font-italic text-danger">This field is required.</div>'
        );
        select.parent().append(errorElement);
      } else {
        chosenContainer.find('input[type="text"]').removeAttr("required");
        select.parent().find(".chosen-error-message").remove();
      }
    });
  });
}

// Preloader JS
$(window).on("turbolinks:load", function () {
  $(".preloader").fadeOut();
  chosenSelectRequired();
});

$(window).on("document:load", function () {
  $(".cover-spin").addClass("d-none");
  chosenSelectRequired();
});

$(document).on("turbolinks:click", function () {
  $(".cover-spin").removeClass("d-none");
});

$(document).on("turbolinks:load", function () {
  $(".cover-spin").addClass("d-none");
});

$(document).on('turbolinks:render', function () {
  $('.cover-spin, .loading').addClass('d-none')
});
