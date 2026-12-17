function initializeDatepicker() {
  $('.datepicker').datetimepicker({
    format: "YYYY-MM-DD"
  });
  $('.datetimepickers').datetimepicker({
    format: 'YYYY-MM-DD HH:mm'
  });

  setTimeout(function(){
    $(".chosen-select").each(function() {
      var $select = $(this);
      if ($select.closest('[data-crm-scaffold]').length) return;
      // Only initialize if element exists, is a select element, and not already initialized
      if ($select.length && $select.is('select') && !$select.next('.chosen-container').length) {
        try {
          $select.chosen({
            allow_single_deselect: true,
            width: '100%'
          });
        } catch (e) {
          // Ignore errors if element is invalid
          console.warn('Chosen initialization failed for element:', $select.attr('id') || $select.attr('class'));
        }
      }
    });
  }, 50);

}

$(document).on('turbolinks:load', function() {
  FontAwesome.dom.i2svg();
  initializeDatepicker();
});

$(document).ready(function() {
  FontAwesome.dom.i2svg();
  initializeDatepicker();

  $(function() {
    // Get all select elements with the chosen-select class
    var chosenSelects = $('.chosen-select');
    // Loop through each select element
    chosenSelects.each(function() {
      // Get the select element and its chosen container
      var select = $(this);
      var chosenContainer = select.next('.chosen-container');
      // Check if the select element already has the required attribute
      if (!(select.val()) && select.is('[required]') == true) {
        // Add the required attribute to the select element and its chosen container
        chosenContainer.find('.chosen-search-input').attr('required', true);
      }
      // Attach an event listener to the select element to remove the required attribute when a value is selected
      select.on('change', function() {
        if (select.val()) {
          chosenContainer.find('.chosen-search-input').removeAttr('required');
          select.parent().find('.chosen-error-message').hide();
        }
        if (!(select.val()) && select.is('[required]') == true) {
          chosenContainer.find('.chosen-search-input').attr('required', true);
        }
      });
    });
  });

});

$(document).on('turbolinks:before-cache', function() {
  $('.chosen-select').chosen('destroy');
  $('.chosen-container').remove();
});