using System;
using System.Windows.Forms;
using System.Reflection;
class ZoneSearch {
 [STAThread] static void Main(){
  using(var form=new Form())
  using(var picker=new ZonePicker()){
    form.Controls.Add(picker);
    picker.CreateControl();
    if(picker.Items.Count!=10)throw new Exception("common");
    foreach(string row in new[]{"美西|America/Los_Angeles","洛杉|America/Los_Angeles","Los Ang|America/Los_Angeles","加州|America/Los_Angeles","北京|Asia/Shanghai","Tokyo|Asia/Tokyo","伦敦|Europe/London","美国 纽约|America/New_York","Sydney|Australia/Sydney"}){
      var parts=row.Split('|');
      picker.Text=parts[0];
      typeof(ComboBox).GetMethod("OnTextUpdate",BindingFlags.NonPublic|BindingFlags.Instance).Invoke(picker,new object[]{EventArgs.Empty});
      picker.SelectedIndex=0;
      if(picker.ZoneId!=parts[1])throw new Exception(row);
    }
    foreach(var id in System.IO.File.ReadAllLines("windows/zones.txt")){
      picker.ZoneId=id;
      if(picker.ZoneId!=id)throw new Exception(id);
    }
    if(picker.Matches("xyzzy123").Length!=0)throw new Exception("invalid");
    Console.WriteLine("PASS search and all 419 zone IDs");
  }
 }
}
