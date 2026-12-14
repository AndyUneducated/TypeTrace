import Foundation

/// Estimates how many Han characters a pinyin letter buffer stands for by
/// splitting it into the fewest valid syllables. Letters that fit no syllable
/// count one each, which matches initial-letter abbreviations ("nh" → 你好).
public enum Pinyin {
    public static func syllableCount(_ buffer: String) -> Int {
        buffer.lowercased().split(separator: "'").reduce(0) { $0 + count(Array($1.utf8)) }
    }

    private static func count(_ bytes: [UInt8]) -> Int {
        let n = bytes.count
        guard n > 0 else { return 0 }
        var best = [Int](repeating: Int.max, count: n + 1)
        best[0] = 0
        for i in 0..<n where best[i] != Int.max {
            best[i + 1] = min(best[i + 1], best[i] + 1)
            var len = 2
            while len <= maxLength && i + len <= n {
                if syllables.contains(String(decoding: bytes[i..<(i + len)], as: UTF8.self)) {
                    best[i + len] = min(best[i + len], best[i] + 1)
                }
                len += 1
            }
        }
        return best[n]
    }

    static let maxLength = 6

    static let syllables: Set<String> = Set("""
    a ai an ang ao
    ba bai ban bang bao bei ben beng bi bian biao bie bin bing bo bu
    ca cai can cang cao ce cen ceng cha chai chan chang chao che chen cheng chi chong chou chu chua chuai chuan chuang chui chun chuo ci cong cou cu cuan cui cun cuo
    da dai dan dang dao de dei den deng di dia dian diao die ding diu dong dou du duan dui dun duo
    e ei en eng er
    fa fan fang fei fen feng fo fou fu
    ga gai gan gang gao ge gei gen geng gong gou gu gua guai guan guang gui gun guo
    ha hai han hang hao he hei hen heng hong hou hu hua huai huan huang hui hun huo
    ji jia jian jiang jiao jie jin jing jiong jiu ju juan jue jun
    ka kai kan kang kao ke kei ken keng kong kou ku kua kuai kuan kuang kui kun kuo
    la lai lan lang lao le lei leng li lia lian liang liao lie lin ling liu lo long lou lu luan lue lun luo lv lve
    ma mai man mang mao me mei men meng mi mian miao mie min ming miu mo mou mu
    na nai nan nang nao ne nei nen neng ni nian niang niao nie nin ning niu nong nou nu nuan nue nuo nv nve
    o ou
    pa pai pan pang pao pei pen peng pi pian piao pie pin ping po pou pu
    qi qia qian qiang qiao qie qin qing qiong qiu qu quan que qun
    ran rang rao re ren reng ri rong rou ru rua ruan rui run ruo
    sa sai san sang sao se sen seng sha shai shan shang shao she shei shen sheng shi shou shu shua shuai shuan shuang shui shun shuo si song sou su suan sui sun suo
    ta tai tan tang tao te tei teng ti tian tiao tie ting tong tou tu tuan tui tun tuo
    wa wai wan wang wei wen weng wo wu
    xi xia xian xiang xiao xie xin xing xiong xiu xu xuan xue xun
    ya yan yang yao ye yi yin ying yo yong you yu yuan yue yun
    za zai zan zang zao ze zei zen zeng zha zhai zhan zhang zhao zhe zhei zhen zheng zhi zhong zhou zhu zhua zhuai zhuan zhuang zhui zhun zhuo zi zong zou zu zuan zui zun zuo
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))
}
