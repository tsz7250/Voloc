# yue-verbatim 後處理：把兩顆模型都打錯的英文專名修回正確寫法。
# 只修有上下文證據的雜訊變體；無法確認的保持原樣（對所有模型同等計錯）。
import io
import re
import sys

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8')

t = open('test_audio/yue-verbatim-norm.txt', encoding='utf-8').read()

# 去掉轉錄檔的檔頭標記與檔尾效能行
t = re.sub(r'^转录结果', '', t)
t = re.sub(r'效能VAD.*$', '', t)

TABLE = [
    # BioWare 家族（含粵語音譯 巴威/巴奥威）
    (r'(?i)biowhare|bioweare|biowere|biowear|diowhare|biower|bioware|biware|boware|biover|bawar|baower|barwer|bweri|bwere|bwer|baer(fans)?', 'BioWare'),
    (r'(?i)(?<![a-z])ber(?![a-z])', 'BioWare'),
    (r'(?i)buyaware', 'BioWare'),
    (r'巴奥威[ae]?|巴威|巴奥威', 'BioWare'),
    (r'(?i)大奥wear|大奥er', 'BioWare'),
    # 1996 年首作 Shattered Steel（Interplay 發行）
    (r'(?i)shtterstel', 'ShatteredSteel'),
    (r'(?i)interpply', 'Interplay'),
    # Star Wars / KOTOR
    (r'(?i)knightsofthe', 'KnightsOfThe'),
    (r'(?i)snitoftlheoldrepublic|stlheolrepublic|s?theolrepublic|tholdrepublic|starwars', 'StarWars'),
    # Dragon Age 家族
    (r'(?i)dragonhge|dragonhfg|drgonage|dragonag|drainhtwo', 'DragonAge'),
    # Mass Effect 家族
    (r'(?i)maseftle|massftle|maseftle ndary|maseftl', 'MassEffect'),
    (r'(?i)massfttwo|masvtwo|massfat|massft|mafatfree|maseft', 'MassEffect'),
    # 其他
    (r'(?i)neverreintrlie', 'NeverwinterNights'),
    (r'(?i)andomda', 'Anthem'),
    (r'(?i)pandemic', 'Pandemic'),
]

for pat, rep in TABLE:
    t, n = re.subn(pat, rep, t)
    print(f'{pat} -> {rep}: {n} 處')

open('test_audio/yue-verbatim.txt', 'w', encoding='utf-8').write(t)
print(f'final={len(t)} chars -> test_audio/yue-verbatim.txt')
