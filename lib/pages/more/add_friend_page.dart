import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:tencent_cloud_chat_sdk/models/v2_tim_user_full_info.dart';
import 'package:wechat_flutter/im/info_handle.dart';
import 'package:wechat_flutter/pages/mine/code_page.dart';
import 'package:wechat_flutter/pages/more/add_friend_details.dart';
import 'package:wechat_flutter/pages/root/user_page.dart';
import 'package:wechat_flutter/provider/global_model.dart';
import 'package:wechat_flutter/tools/tr_app.dart';
import 'package:wechat_flutter/tools/wechat_flutter.dart';
import 'package:wechat_flutter/ui/view/list_tile_view.dart';
import 'package:wechat_flutter/ui/view/search_main_view.dart';
import 'package:wechat_flutter/ui/view/search_tile_view.dart';

class AddFriendPage extends StatefulWidget {
  @override
  _AddFriendPageState createState() => new _AddFriendPageState();
}

class _AddFriendPageState extends State<AddFriendPage> {
  bool isSearch = false;
  bool showBtn = false;
  bool isResult = false;

  String? currentUser;

  FocusNode searchF = new FocusNode();
  TextEditingController searchC = new TextEditingController();

  Widget buildItem(Map<String, String> item) {
    return new ListTileView(
      border: item['id'] == 'radar'
          ? null
          : Border(top: BorderSide(color: lineColor, width: 0.2)),
      title: item['title']!,
      label: item['label'],
      icon: strNoEmpty(item['icon'])
          ? item['icon']!
          : 'assets/images/favorite.webp',
      fit: BoxFit.cover,
      onPressed: () {
        if (item['id'] == 'radar') {
          Get.to<void>(new UserPage());
        } else {
          showToast(trApp('Em breve', en: 'Coming soon'));
        }
      },
    );
  }

  Widget body() {
    final model = Provider.of<GlobalModel>(context);

    List<Map<String, String>> data = [
      {
        'id': 'radar',
        'icon': contactAssets + 'ic_reda.webp',
        'title': trApp('Radar de amigos', en: 'Friends Radar'),
        'label': trApp('Veja quem está no app e adicione',
            en: 'See who is on the app and add them'),
      },
      {
        'id': 'scan',
        'icon': contactAssets + 'ic_scanqr.webp',
        'title': trApp('Escanear', en: 'Scan'),
        'label': trApp('Escanear QR code de contato',
            en: 'Scan a contact QR code'),
      },
    ];
    var content = [
      new SearchMainView(
        text: trApp('E-mail do amigo', en: "Friend's e-mail"),
        onTap: () {
          isSearch = true;
          setState(() {});
          searchF.requestFocus();
        },
      ),
      new Padding(
        padding: EdgeInsets.only(top: 15.0, bottom: 30.0),
        child: new Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            new Text(
              trApp('Meu e-mail: ', en: 'My e-mail: ') +
                  '${currentUser ?? model.account}',
              style: TextStyle(color: mainTextColor, fontSize: 14.0),
            ),
            new SizedBox(width: mainSpace * 1.5),
            new InkWell(
              child: new Image.asset('assets/images/mine/ic_small_code.png',
                  color: mainTextColor.withOpacity(0.7)),
              onTap: () => Get.to<void>(new CodePage()),
            )
          ],
        ),
      ),
      new Column(children: data.map(buildItem).toList())
    ];

    return new Column(children: content);
  }

  List<Widget> searchBody() {
    if (isResult) {
      return [
        new Container(
          color: Colors.white,
          width: Get.width,
          height: 110.0,
          alignment: Alignment.center,
          child: new Text(
            trApp('Usuário não encontrado', en: 'User not found'),
            style: TextStyle(color: mainTextColor),
          ),
        ),
        new SizedBox(height: mainSpace),
        new SearchTileView(searchC.text, type: 1),
        new Container(
          color: Colors.white,
          width: Get.width,
          height: (Get.height - 185 * 1.38),
        )
      ];
    } else {
      return [
        new SearchTileView(
          searchC.text,
          onPressed: () => search(searchC.text),
        ),
        new Container(
          color: strNoEmpty(searchC.text) ? Colors.white : appBarColor,
          width: Get.width,
          height: strNoEmpty(searchC.text)
              ? (Get.height - 65 * 2.1) - winKeyHeight(context)
              : Get.height,
        )
      ];
    }
  }

  @override
  void initState() {
    super.initState();
    getUser();
  }

  getUser() async {
    // if (Platform.isAndroid) {
    //   currentUser = await im.getCurrentLoginUser();
    // } else {
    //   currentUser = null;
    // }
    setState(() {});
  }

  unFocusMethod() {
    searchF.unfocus();
    isSearch = false;
    if (isResult) isResult = !isResult;
    setState(() {});
  }

  // Buscar amigo
  Future search(String userName) async {
    final List<V2TimUserFullInfo> data = await getUsersProfile([userName]);
    if (data.isEmpty) {
      showToast(trApp('Usuário não encontrado', en: 'User not found'));
      return;
    }
    setState(() {
      if (Platform.isIOS) {
        V2TimUserFullInfo model = data[0];
        if (model.allowType != null) {
          Get.to<void>(new AddFriendsDetails('search', model.userID!,
              model.faceUrl!, model.nickName!, model.gender!));
        } else {
          isResult = true;
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    var leading = new InkWell(
      child: new Container(
        width: 15,
        height: 28,
        child: new Icon(CupertinoIcons.back, color: Colors.black),
      ),
      onTap: () => unFocusMethod(),
    );

    // ignore: unused_element
    List<Widget> searchView() {
      return [
        new Expanded(
          child: new TextField(
            focusNode: searchF,
            controller: searchC,
            style: TextStyle(textBaseline: TextBaseline.alphabetic),
            decoration:
                InputDecoration(hintText: trApp('E-mail do amigo', en: "Friend's e-mail"),
                    border: InputBorder.none),
            onChanged: (txt) {
              if (strNoEmpty(searchC.text))
                showBtn = true;
              else
                showBtn = false;
              if (isResult) isResult = false;

              setState(() {});
            },
            textInputAction: TextInputAction.search,
            onSubmitted: (txt) => search(txt),
          ),
        ),
        strNoEmpty(searchC.text)
            ? new InkWell(
                child: new Image.asset('assets/images/ic_delete.webp'),
                onTap: () {
                  searchC.text = '';
                  setState(() {});
                },
              )
            : new Container()
      ];
    }

    var bodyView = new SingleChildScrollView(
      child: isSearch
          ? new GestureDetector(
              child: new Column(children: searchBody()),
              onTap: () => unFocusMethod(),
            )
          : body(),
    );

    return WillPopScope(
      child: new Scaffold(
        backgroundColor: appBarColor,
        appBar: new ComMomBar(
          leadingW: isSearch ? leading : null,
          title: trApp('Adicionar amigo', en: 'Add friend'),
          titleW: isSearch ? new Row(children: searchView()) : null,
        ),
        body: bodyView,
      ),
      onWillPop: () async {
        if (isSearch) {
          unFocusMethod();
        } else {
          Navigator.pop(context);
        }
        return true;
      },
    );
  }
}
