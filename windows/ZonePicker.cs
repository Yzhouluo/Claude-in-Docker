using System;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using System.Windows.Forms;

// City and territory names derived from Unicode CLDR via Babel. See CLDR-LICENSE.txt.
internal sealed class ZonePicker:ComboBox {
  readonly string[][] all;
  bool filtering;
  static string Key(string s){return Regex.Replace(s.ToLowerInvariant(),@"[\s_./-]+","");}
  static string Label(string[] r){return r[1]+"  ·  "+r[0];}
  internal ZonePicker(){
    DropDownStyle=ComboBoxStyle.DropDown;MaxDropDownItems=10;IntegralHeight=true;
    AccessibleName="桌面时区，输入城市或地区";
    using(var f=new StreamReader(typeof(ZonePicker).Assembly.GetManifestResourceStream("zones"))){
      all=f.ReadToEnd().Split(new[]{'\r','\n'},StringSplitOptions.RemoveEmptyEntries).Select(s=>s.Split('|')).ToArray();
    }
    Fill("");
    TextUpdate+=delegate{
      if(filtering)return;
      string query=Text;int pos=SelectionStart;
      filtering=true;
      try{
        Fill(query);SelectedIndex=-1;
        DroppedDown=Items.Count>0;
        Text=query;Select(Math.Min(query.Length,pos),0);
      }finally{filtering=false;}
    };
    KeyDown+=delegate(object sender,KeyEventArgs e){
      if(e.KeyCode==Keys.Enter&&DroppedDown&&Items.Count>0){
        if(SelectedIndex<0)SelectedIndex=0;
        DroppedDown=false;e.SuppressKeyPress=true;
      }
    };
    Enter+=delegate{BeginInvoke((Action)SelectAll);};
    MouseClick+=delegate{if(!DroppedDown&&ZoneId!=null)SelectAll();};
    DropDown+=delegate{
      if(filtering)return;
      string id=ZoneId;
      if(id!=null&&Items.Count>0&&Items[0].ToString()!=Label(all[0]))ZoneId=id;
    };
  }
  internal string[] Matches(string text){
    var terms=Regex.Split(text.Trim(),@"\s+").Select(Key).Where(s=>s.Length>0).ToArray();
    if(terms.Length==0)return all.Take(10).Select(Label).ToArray();
    string q=Key(text);
    return all.Where(r=>terms.All(t=>r.Any(v=>Key(v).Contains(t))))
      .OrderBy(r=>r.Take(2).Any(v=>Key(v)==q)?0:
        Key(r[1]).StartsWith(q)||Key(r[0].Substring(r[0].LastIndexOf('/')+1)).StartsWith(q)?1:
        r.Skip(2).Any(v=>Key(v)==q)?2:3)
      .Take(20).Select(Label).ToArray();
  }
  void Fill(string query){
    BeginUpdate();
    try{Items.Clear();Items.AddRange(Matches(query));}finally{EndUpdate();}
  }
  internal string ZoneId{
    get{
      var row=all.FirstOrDefault(r=>Label(r)==Text||r[0].Equals(Text,StringComparison.OrdinalIgnoreCase));
      return row==null?null:row[0];
    }
    set{
      Fill("");var row=all.FirstOrDefault(r=>r[0]==value);
      if(row==null){Text=value??"";return;}
      var label=Label(row);if(!Items.Contains(label))Items.Add(label);
      SelectedItem=label;
    }
  }
}
