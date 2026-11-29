import 'dart:convert';

abstract final class WebTheme {
  /// LCode 主键；同时兼容写旧键 `zcode-theme`，保证重开或回退首帧不闪底色。
  static const storageKey = 'lcode-theme';
  static const legacyStorageKey = 'zcode-theme';

  static String storageValue(bool dark) => dark ? 'zai-dark' : 'zai-light';

  static String _surfaceValue(bool dark) => dark ? 'dark' : 'light';

  static String seedScript(bool dark) =>
      '(function(){'
      'var v=${_q(storageValue(dark))};'
      'var s=${_q(_surfaceValue(dark))};'
      'try{localStorage.setItem(${_q(storageKey)},v);'
      'localStorage.setItem(${_q(legacyStorageKey)},v)}'
      'catch(e){}'
      'try{var el=document.documentElement;'
      'if(el){'
      'el.setAttribute("data-lcode-bootstrap-theme",s);'
      'el.setAttribute("data-lcode-browser-theme-surface",s);'
      'el.style.colorScheme=s;'
      'el.classList.toggle("dark",${dark ? 'true' : 'false'});'
      'el.classList.toggle("theme-zai-dark",${dark ? 'true' : 'false'});'
      'el.classList.toggle("theme-zai-light",${dark ? 'false' : 'true'});'
      '}}catch(e){}'
      '})()';

  static String applyScript(bool dark) =>
      '(function(){'
      'var d=${dark ? 'true' : 'false'};'
      'var v=${_q(storageValue(dark))};'
      'var s=${_q(_surfaceValue(dark))};'
      'try{localStorage.setItem(${_q(storageKey)},v);'
      'localStorage.setItem(${_q(legacyStorageKey)},v)}'
      'catch(e){}'
      'try{var el=document.documentElement;'
      'if(el){'
      'el.setAttribute("data-lcode-bootstrap-theme",s);'
      'el.setAttribute("data-lcode-browser-theme-surface",s);'
      'el.style.colorScheme=s;'
      'el.classList.toggle("dark",d);'
      'el.classList.toggle("theme-zai-dark",d);'
      'el.classList.toggle("theme-zai-light",!d);'
      '}}catch(e){}'
      '})()';

  static String _q(String s) => jsonEncode(s);
}
