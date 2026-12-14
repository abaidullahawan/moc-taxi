$(document).on('ready turbolinks:load', function () {

  $('.sidebar-toggle').on('click', function () {

    if (window.innerWidth < 1024) {
      // ===== MOBILE =====
      $('#sidebar-container').toggleClass('active');

    } else {
      // ===== DESKTOP =====
      $('#sidebar').toggleClass('active');
      $('#sidebar-container').toggleClass('active');
      $('#content').toggleClass('active');
    }

  });

});
