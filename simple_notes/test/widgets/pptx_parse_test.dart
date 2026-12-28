import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/widgets/file_viewers.dart';

Map<String, List<int>> pptx(Map<String, String> entries) =>
    entries.map((k, v) => MapEntry(k, utf8.encode(v)));

void main() {
  test('slide completo: título, grupo, conector, tabela, campo', () {
    final slides = parsePptx(pptx({
      'ppt/presentation.xml':
          '<p:presentation><p:sldIdLst><p:sldId id="256" r:id="rId2"/>'
              '</p:sldIdLst></p:presentation>',
      // Alvo absoluto, como outras ferramentas geram.
      'ppt/_rels/presentation.xml.rels':
          '<Relationships><Relationship Id="rId2" '
              'Target="/ppt/slides/slide1.xml"/></Relationships>',
      'ppt/slides/slide1.xml': '<p:sld><p:cSld><p:spTree>'
          '<p:sp><p:nvSpPr><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr>'
          '<p:txBody><a:p><a:r><a:t>Título</a:t></a:r></a:p></p:txBody></p:sp>'
          '<p:grpSp><p:sp><p:txBody><a:p><a:r><a:t>Dentro do grupo</a:t>'
          '</a:r></a:p></p:txBody></p:sp></p:grpSp>'
          '<p:cxnSp><p:txBody><a:p><a:r><a:t>Texto do conector</a:t></a:r>'
          '<a:br/><a:fld type="slidenum"><a:t>1</a:t></a:fld></a:p>'
          '</p:txBody></p:cxnSp>'
          '<p:graphicFrame><a:graphic><a:graphicData><a:tbl>'
          '<a:tr><a:tc><a:txBody><a:p><a:r><a:t>A1</a:t></a:r></a:p>'
          '</a:txBody></a:tc><a:tc><a:txBody><a:p><a:r><a:t>B1</a:t></a:r>'
          '</a:p></a:txBody></a:tc></a:tr>'
          '</a:tbl></a:graphicData></a:graphic></p:graphicFrame>'
          '</p:spTree></p:cSld></p:sld>',
    }));

    expect(slides, hasLength(1));
    final text = slides.single.plainText;
    expect(text, contains('Título'));
    expect(text, contains('Dentro do grupo'));
    expect(text, contains('Texto do conector'));
    expect(text, contains('A1 B1'));
    expect(slides.single.blocks.whereType<DocxTable>(), hasLength(1));
  });

  test('desenho: fundo, cor da forma, posição e texto colorido', () {
    final slides = parsePptx(pptx({
      'ppt/presentation.xml':
          '<p:presentation><p:sldSz cx="12192000" cy="6858000"/></p:presentation>',
      'ppt/theme/theme1.xml':
          '<a:theme><a:themeElements><a:clrScheme>'
              '<a:dk1><a:srgbClr val="000000"/></a:dk1>'
              '<a:lt1><a:srgbClr val="FFFFFF"/></a:lt1>'
              '<a:accent2><a:srgbClr val="107082"/></a:accent2>'
              '</a:clrScheme></a:themeElements></a:theme>',
      'ppt/slides/slide1.xml': '<p:sld><p:cSld>'
          '<p:bg><p:bgPr><a:solidFill><a:srgbClr val="00292E"/></a:solidFill>'
          '</p:bgPr></p:bg><p:spTree>'
          '<p:sp><p:spPr><a:xfrm><a:off x="0" y="0"/>'
          '<a:ext cx="12192000" cy="1000000"/></a:xfrm>'
          '<a:solidFill><a:schemeClr val="accent2"/></a:solidFill></p:spPr>'
          '<p:txBody><a:p><a:r><a:rPr sz="3000" b="1">'
          '<a:solidFill><a:srgbClr val="FFFFFF"/></a:solidFill></a:rPr>'
          '<a:t>Título</a:t></a:r></a:p></p:txBody></p:sp>'
          '</p:spTree></p:cSld></p:sld>',
    }));

    final slide = slides.single;
    expect(slide.background, 0xFF00292E);
    expect(slide.elements, hasLength(1));
    final el = slide.elements.single;
    expect(el.fill, 0xFF107082);
    expect(el.w, 1);
    expect(el.paras.single.runs.single.color, 0xFFFFFFFF);
    expect(el.paras.single.runs.single.sizePt, 30);
    expect(el.paras.single.runs.single.bold, isTrue);
  });

  test('cor e negrito no defRPr do parágrafo, trecho sem rPr', () {
    final slides = parsePptx(pptx({
      'ppt/slides/slide1.xml': '<p:sld><p:cSld>'
          '<p:bg><p:bgPr><a:solidFill><a:srgbClr val="091226"/></a:solidFill>'
          '</p:bgPr></p:bg><p:spTree>'
          '<p:sp><p:spPr><a:xfrm><a:off x="0" y="0"/>'
          '<a:ext cx="6000000" cy="600000"/></a:xfrm><a:noFill/></p:spPr>'
          '<p:txBody><a:p><a:pPr><a:defRPr sz="2700" b="1">'
          '<a:solidFill><a:srgbClr val="F4F7FC"/></a:solidFill></a:defRPr>'
          '</a:pPr><a:r><a:t>Modelo e metodologia</a:t></a:r></a:p>'
          '</p:txBody></p:sp></p:spTree></p:cSld></p:sld>',
    }));

    final run = slides.single.elements.single.paras.single.runs.single;
    expect(run.color, 0xFFF4F7FC);
    expect(run.sizePt, 27);
    expect(run.bold, isTrue);
    expect(slides.single.background, 0xFF091226);
  });

  test('global: gradiente, rotação, grupo, oculto e preset', () {
    final slides = parsePptx(pptx({
      'ppt/presentation.xml':
          '<p:presentation><p:sldSz cx="10000000" cy="5000000"/></p:presentation>',
      'ppt/slides/slide1.xml': '<p:sld><p:cSld><p:spTree>'
          '<p:grpSp><p:grpSpPr><a:xfrm>'
          '<a:off x="0" y="0"/><a:ext cx="5000000" cy="5000000"/>'
          '<a:chOff x="0" y="0"/><a:chExt cx="10000000" cy="10000000"/>'
          '</a:xfrm></p:grpSpPr>'
          '<p:sp><p:spPr><a:xfrm rot="5400000">'
          '<a:off x="2000000" y="0"/><a:ext cx="2000000" cy="1000000"/>'
          '</a:xfrm><a:prstGeom prst="triangle"><a:avLst/></a:prstGeom>'
          '<a:gradFill><a:gsLst>'
          '<a:gs pos="0"><a:srgbClr val="FF0000"/></a:gs>'
          '<a:gs pos="100000"><a:srgbClr val="0000FF"/></a:gs>'
          '</a:gsLst><a:lin ang="5400000"/></a:gradFill></p:spPr></p:sp>'
          '</p:grpSp>'
          '<p:sp><p:nvSpPr><p:cNvPr id="9" name="Oculto" hidden="1"/>'
          '</p:nvSpPr><p:spPr><a:xfrm><a:off x="0" y="0"/>'
          '<a:ext cx="1000000" cy="1000000"/></a:xfrm></p:spPr>'
          '<p:txBody><a:p><a:r><a:t>Não aparece</a:t></a:r></a:p>'
          '</p:txBody></p:sp>'
          '</p:spTree></p:cSld></p:sld>',
    }));

    final slide = slides.single;
    expect(slide.plainText, isNot(contains('Não aparece')));
    expect(slide.elements, hasLength(1));
    final el = slide.elements.single;
    expect(el.gradient, [0xFFFF0000, 0xFF0000FF]);
    expect(el.gradientAngle, 90);
    expect(el.rotation, 90);
    expect(el.preset, 'triangle');
    // Grupo reduz pela metade: x 2M/10M -> 1M/10M do slide.
    expect(el.x, closeTo(0.1, 0.001));
    expect(el.w, closeTo(0.1, 0.001));
  });

  test('SmartArt lê o texto do diagrama, sem duplicar o fallback', () {
    final slides = parsePptx(pptx({
      'ppt/slides/slide1.xml': '<p:sld><p:cSld><p:spTree>'
          '<mc:AlternateContent><mc:Choice>'
          '<p:graphicFrame><a:graphic><a:graphicData>'
          '<dgm:relIds r:dm="rId3"/></a:graphicData></a:graphic>'
          '</p:graphicFrame></mc:Choice>'
          '<mc:Fallback><p:sp><p:txBody><a:p><a:r><a:t>Etapa um</a:t>'
          '</a:r></a:p></p:txBody></p:sp></mc:Fallback>'
          '</mc:AlternateContent>'
          '</p:spTree></p:cSld></p:sld>',
      'ppt/slides/_rels/slide1.xml.rels':
          '<Relationships><Relationship Id="rId3" '
              'Target="../diagrams/data1.xml"/></Relationships>',
      'ppt/diagrams/data1.xml':
          '<dgm:dataModel><dgm:ptLst><dgm:pt><dgm:t><a:p><a:r>'
              '<a:t>Etapa um</a:t></a:r></a:p></dgm:t></dgm:pt>'
              '</dgm:ptLst></dgm:dataModel>',
    }));

    expect(slides.single.plainText, 'Etapa um');
  });
}
