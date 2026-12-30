from html.parser import HTMLParser
import re

class HeadingReader:
    def __init__(self):
        self.sections = []
        self.is_heading = False
        
    
    def  pieces(self,html):
         return re.findall(r"<[^>]+>|[^<]+", html)
           
    
    def feed(self, html):

         for piece in self.pieces(html):
             if piece in ("<h2>", "<h3>"):
                 self.is_heading = True
                 self.sections.append({"heading": "", "text": ""})
             elif piece in ("</h2>", "</h3>"):
                 self.is_heading = False
             elif piece.startswith("<"):
                 continue    
             elif self.is_heading:
                  self.sections[-1]["heading"] += piece
             else:
                  if not self.sections:
                      self.sections.append({"heading": "", "text": ""})
                  self.sections[-1]["text"] += piece     

            

def split_sections(html):
    parsed_elements = HeadingReader()
    parsed_elements.feed(html)
    return parsed_elements.sections


