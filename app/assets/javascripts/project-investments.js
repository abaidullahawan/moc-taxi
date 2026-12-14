function project_investments_users(event){
  var project_id = event.target.value
  $.ajax({
    url: '/project_investments/project_users',
    type: 'GET',
    data: { project_id: project_id },
    dataType: 'script',
    success: function (result) {
      var options = "<option value='0'>Select the user</option>";
        var result_data = JSON.parse(result)
        for(var i = 0; i < result_data.length; i++){
          options += "<option value='" + result_data[i].id + "'>" + result_data[i].name + "</option>";
        }
        $($('.sys-user-select-container')[0]).find('select').html(options)
        $($('.sys-user-select-container')[0]).find('select').trigger('chosen:updated');
    },
    error: function (){
    }
  });
}
